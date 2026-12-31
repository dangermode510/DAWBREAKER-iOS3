// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the New Tape pop-up's plan and CREATE PROJECT (R NEW TAPE)
//
// `NewTapeSelfTest.run` is pure (Model/NewProjectPlan.swift; tools/newtape/check.sh runs it on
// Linux). `newTapeRegressions` makes projects on a throw-away session the way CREATE PROJECT does.

enum NewTapeSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Tempo: typed, clamped, one decimal.
        check(NewProjectPlan.tempo(from: "92") == 92 && NewProjectPlan.tempo(from: " 92.5 bpm") == 92.5
              && NewProjectPlan.tempo(from: "92,5") == 92.5, "R NEW TAPE: a typed tempo must be read")
        check(NewProjectPlan.tempo(from: "5") == 20 && NewProjectPlan.tempo(from: "999") == 400,
              "R NEW TAPE: a tempo must stay inside 20…400")
        check(NewProjectPlan.tempo(from: "fast") == nil && NewProjectPlan.tempo(from: "") == nil, "R NEW TAPE: a tempo that isn't a number must be ignored")
        check(NewProjectPlan.clampedTempo(97.34) == 97.3 && NewProjectPlan.clampedTempo(.nan) == 120, "R NEW TAPE: a tempo keeps one decimal")
        check(NewProjectPlan.tempoText(120) == "120" && NewProjectPlan.tempoText(92.5) == "92.5", "R NEW TAPE: the tempo field must read 120 or 92.5")
        // Metre.
        check(NewProjectPlan.clampedBeats(0) == 1 && NewProjectPlan.clampedBeats(40) == 16 && NewProjectPlan.clampedBeats(7) == 7,
              "R NEW TAPE: beats per bar must stay inside 1…16")
        // Name.
        var plan = NewProjectPlan()
        check(plan.resolvedName(takenStems: ["Untitled"]) == .success("Untitled 2"), "R NEW TAPE: a blank name must take the first free Untitled name")
        plan.name = "  Night Drive "
        check(plan.resolvedName(takenStems: ["Untitled"]) == .success("Night Drive"), "R NEW TAPE: a typed name must be used, trimmed")
        plan.name = "night drive"
        if case .failure(let r) = plan.resolvedName(takenStems: ["Night Drive"]) {
            check(r.reason.contains("night drive"), "R NEW TAPE: a taken name must be refused, saying which")
        } else {
            check(false, "R NEW TAPE: another project's name must be refused")
        }
        plan.name = ".hidden"
        if case .success = plan.resolvedName(takenStems: []) { check(false, "R NEW TAPE: a hidden-file name must be refused") }
        // Tempo, key, metre into the song.
        plan.tempo = 87.25; plan.keyRoot = 9; plan.scaleID = "dorian"; plan.beatsPerBar = 3
        var tempo = 120.0, key = MusicalKey(), metre = TimeSignature()
        plan.applyTiming(to: &tempo, key: &key, metre: &metre)
        check(tempo == 87.3 && key.root == 9 && key.scaleID == "dorian" && !key.minor && metre.beatsPerBar == 3 && metre.beatUnit == 4,
              "R NEW TAPE: the song must take the plan's tempo, key, scale and beats per bar")
        plan.scaleID = "harmonic-minor"
        plan.applyTiming(to: &tempo, key: &key, metre: &metre)
        check(key.minor, "R NEW TAPE: a minor scale must read as minor")
        // Starting from a template's song.
        var k = MusicalKey(); k.root = 5; k.minor = false
        let s = NewProjectPlan.starting(template: "Studio", song: (tempo: 140, key: k, metre: TimeSignature(beatsPerBar: 6, beatUnit: 4)))
        check(s.template == "Studio" && s.tempo == 140 && s.keyRoot == 5 && s.scaleID == "major" && s.beatsPerBar == 6 && s.name.isEmpty && s.tracks.isEmpty,
              "R NEW TAPE: picking a template must fill its tempo, key and metre, name blank")
    }
}

@MainActor extension SelfTest {
    static func newTapeRegressions(_ check: (Bool, String) -> Void) {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-NEWTAPE-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var plan = NewProjectPlan()
        plan.name = "Night Drive"; plan.tempo = 92; plan.keyRoot = 7; plan.scaleID = "dorian"; plan.beatsPerBar = 3
        plan.tracks = [NewProjectTrack(kind: .audio), NewProjectTrack(kind: .midi), NewProjectTrack(kind: .midi, instrument: Session.defaultInstrument)]
        check(s.createProject(plan) == nil, "R NEW TAPE: CREATE PROJECT must make the project")
        let p = s.project
        check(p.name == "Night Drive" && p.tempo == 92 && p.key.root == 7 && p.key.scaleID == "dorian" && p.timeSignature.beatsPerBar == 3,
              "R NEW TAPE: the project must have the name, tempo, key, scale and metre picked")
        check(p.tracks.map(\.kind) == [.audio, .midi, .midi], "R NEW TAPE: the tracks must be added in the order picked")
        check(p.tracks.filter { $0.kind == .midi }.allSatisfy { $0.instrument != nil }, "R NEW TAPE: every MIDI track must have an instrument")
        check(!s.history.canUndo, "R NEW TAPE: a new project starts with nothing to undo")
        check(fm.fileExists(atPath: s.store.url(for: p).path), "R NEW TAPE: the project must be saved at once")
        check(s.createProject(plan) != nil && s.project.id == p.id, "R NEW TAPE: a taken name must be refused, staying on the song")
        // File write must precede switching the live session. A dangling symlink is not
        // a valid project destination and must never replace the old song.
        let blocked = folder.appendingPathComponent("Blocked.dawbreaker")
        do {
            try fm.createSymbolicLink(at: blocked, withDestinationURL: folder.appendingPathComponent("Missing.dawbreaker"))
            var bad = NewProjectPlan(); bad.name = "Blocked"
            let before = s.project.id
            check(s.createProject(bad) != nil && s.project.id == before &&
                  (try? s.store.load(s.store.url(for: p)))?.id == p.id,
                  "R NEW TAPE: failed first save keeps the active song and reports failure")
            try fm.removeItem(at: blocked)
        } catch { check(false, "R NEW TAPE: refused-write fixture failed \(error)") }
        s.enterProjectsManager()
        check(s.studioIsParked && s.store.listProjects().count == 1,
              "R NEW TAPE: return to Projects leaves only the named saved tape")
        let reopened = Session(engine: AudioEngine(), store: s.store)
        let saved = s.store.url(for: p)
        check(reopened.load(projectAt: saved) && reopened.project.name == "Night Drive" &&
              reopened.project.id == p.id && reopened.project.tracks.map(\.kind) == [.audio, .midi, .midi],
              "R NEW TAPE: another studio reopens the chosen name and every created track")
        check(s.createProject(NewProjectPlan()) == nil && s.project.name == "Untitled" && s.project.tracks.isEmpty && s.project.tempo == 120,
              "R NEW TAPE: a blank pop-up must make an empty Untitled project")
    }
}
