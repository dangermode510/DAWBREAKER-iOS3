// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - New Tape (the Projects page): what the new project starts with
//
// The New Tape pop-up (UI/NewTapeWindow.swift) fills one `NewProjectPlan`: the name (blank =
// the first free Untitled name), the template it starts from, tempo, key and scale, beats per
// bar, and the tracks to add (audio, or MIDI with an instrument). CREATE PROJECT hands it to
// `Session.createProject` (Model/Session+Templates.swift). Pure, so tools/newtape/check.sh runs
// it on Linux.

/// One track the new project gets on top of its template's.
struct NewProjectTrack: Identifiable, Equatable {
    enum Kind: String, Equatable { case audio, midi }
    var id = UUID()
    var kind: Kind
    /// MIDI: the instrument picked; nil = the default for new (MS26 unless a default patch is set).
    var instrument: PluginSource? = nil
}

struct NewProjectPlan: Equatable {
    /// As typed; blank takes the first free Untitled name.
    var name = ""
    /// The template it starts from: nil = empty, else a template's name.
    var template: String? = nil
    var tempo: Double = 120
    var keyRoot: Int = 2
    var scaleID: String = "minor"
    var beatsPerBar: Int = 4
    var tracks: [NewProjectTrack] = []

    static let tempoRange: ClosedRange<Double> = 20...400
    static let beatsRange: ClosedRange<Int> = 1...16
    /// The time signatures offered as one tap (the beat is a quarter note).
    static let commonBeats = [2, 3, 4, 5, 6, 7]

    /// The tempo as the app keeps it: inside 20…400, one decimal.
    static func clampedTempo(_ t: Double) -> Double {
        guard t.isFinite else { return 120 }
        return (min(max(t, tempoRange.lowerBound), tempoRange.upperBound) * 10).rounded() / 10
    }

    /// A typed tempo ("92", "92.5", " 140 bpm"), or nil when it isn't a number.
    static func tempo(from typed: String) -> Double? {
        let digits = typed.lowercased().replacingOccurrences(of: "bpm", with: "").replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Double(digits), v.isFinite else { return nil }
        return clampedTempo(v)
    }

    /// "120" or "92.5".
    static func tempoText(_ t: Double) -> String {
        t.rounded() == t ? String(Int(t)) : String(format: "%.1f", t)
    }

    static func clampedBeats(_ b: Int) -> Int { min(max(b, beatsRange.lowerBound), beatsRange.upperBound) }

    /// The name the project is created under, or why it can't be: blank = the first free
    /// Untitled name; another project's name is refused.
    func resolvedName(takenStems: [String]) -> Result<String, NameRefused> {
        let typed = ProjectRename.cleaned(name)
        if typed.isEmpty { return .success(ProjectRename.firstFree(takenStems: takenStems)) }
        if let problem = ProjectRename.problem(typed, current: "", takenStems: takenStems) { return .failure(NameRefused(reason: problem)) }
        return .success(typed)
    }

    struct NameRefused: Error, Equatable { let reason: String }

    /// The plan's tempo, key and metre written into the song (the rest of the song is the template's).
    func applyTiming(to tempo: inout Double, key: inout MusicalKey, metre: inout TimeSignature) {
        tempo = NewProjectPlan.clampedTempo(self.tempo)
        key.root = max(0, min(11, keyRoot))
        key.scaleID = scaleID
        key.minor = scaleID.contains("minor")
        metre = TimeSignature(beatsPerBar: NewProjectPlan.clampedBeats(beatsPerBar), beatUnit: 4)
    }

    /// The pop-up's start: the template's tempo, key and metre when there is one, else a new song's.
    static func starting(template: String?, song: (tempo: Double, key: MusicalKey, metre: TimeSignature)) -> NewProjectPlan {
        var p = NewProjectPlan()
        p.template = template
        p.tempo = clampedTempo(song.tempo)
        p.keyRoot = song.key.root
        p.scaleID = song.key.scaleID ?? (song.key.minor ? "minor" : "major")
        p.beatsPerBar = clampedBeats(song.metre.beatsPerBar)
        return p
    }
}
