// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: templates, Save As…, new songs' names (R PROJECT TEMPLATES)
//
// `ProjectTemplateSelfTest.run` is pure (what a template keeps, its file, the default, the
// names a new song and a copy take); tools/templates/check.sh runs it on Linux.
// `projectTemplateRegressions` uses a throw-away session: Save As… leaves the original file,
// gives the copy its own id and keeps undo on the copy; a song made from a template.

enum ProjectTemplateSelfTest {
    static let ms26 = PluginSource.internalModule(typeID: "ms26")

    /// A song with something in every place a template decides about.
    static func sampleSong() -> Project {
        var p = Project()
        p.name = "Night Drive"
        p.tempo = 92
        p.timeSignature.beatsPerBar = 3
        p.key.root = 7
        p.songTranspose = 2
        p.masterPitchSemitones = -3
        p.monitorLevel = 0.5
        var keys = Track(name: "Keys", kind: .midi)
        keys.faderDecibels = -6
        keys.pan = 0.4
        keys.mute = true
        keys.sendLevels = [0.5, 0, 0]
        keys.recordArmed = true
        keys.instrument = InstrumentSlot(source: .internalModule(typeID: "other-synth"))
        keys.rack.chainBypassed = true      // stands for the Audio FX the track carries
        var midiClip = Region(kind: .midi, name: "Chords", startBeats: 0, lengthBeats: 4)
        midiClip.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1)]
        keys.regions = [midiClip]
        keys.automation = [AutomationLane(target: .volume), AutomationLane(target: .parameter(instance: UUID(), id: ParameterID("cutoff")))]
        keys.automationMode = .latch
        var vox = Track(name: "Vox", kind: .audio)
        let clipID = UUID(), takeID = UUID()
        var audio = Region(kind: .audio, name: "Take", startBeats: 0, lengthBeats: 8)
        audio.audioClipID = clipID
        audio.takes = [AudioTake(name: "Take 2", audioClipID: takeID)]
        vox.regions = [audio]
        vox.frozenClipID = UUID()
        var lane = Track(name: "Kick", kind: .midi)
        lane.seqLane = BeatLane()
        lane.instrument = InstrumentSlot(source: .internalModule(typeID: "kit"))
        p.tracks = [keys, vox, lane]
        func clip(_ id: UUID, _ name: String) -> AudioClip {
            AudioClip(id: id, name: name, fileName: "\(id.uuidString).wav", sampleRate: 48_000, frames: 48_000, channels: 2)
        }
        p.audioClips = [clip(clipID, "a"), clip(takeID, "b"), clip(UUID(), "unused")]
        return p
    }

    static func run(_ check: (Bool, String) -> Void) {
        let song = sampleSong()
        let fresh = Project()

        // The defaults are the ones asked for: mixer, plug-ins, tempo; no clips, automation, media.
        let d = TemplateOptions()
        check(d.includeMixer && d.includePlugins && d.includeTempo && !d.includeClips && !d.includeAutomation && !d.includeMedia,
              "R PROJECT TEMPLATES: a new template must start with Mixer, Plug-ins and Tempo on, Clips, Automation and Media off")

        // Defaults: tracks, mixer, plug-ins and tempo stay; clips, automation and media go.
        let a = ProjectTemplateRule.strip(song, d, defaultInstrument: ms26)
        check(a.tracks.map(\.name) == ["Keys", "Vox", "Kick"], "R PROJECT TEMPLATES: every track must stay, in order")
        check(a.tempo == 92 && a.timeSignature.beatsPerBar == 3 && a.key.root == 7 && a.songTranspose == 2 && a.masterPitchSemitones == -3,
              "R PROJECT TEMPLATES: Tempo & Key on must keep tempo, metre, key and transpose")
        check(a.tracks[0].faderDecibels == -6 && a.tracks[0].pan == 0.4 && a.tracks[0].mute && a.tracks[0].sendLevels[0] == 0.5,
              "R PROJECT TEMPLATES: Mixer on must keep faders, pan, mutes and sends")
        check(a.tracks[0].instrument?.source == .internalModule(typeID: "other-synth") && a.tracks[0].rack.chainBypassed,
              "R PROJECT TEMPLATES: Plug-ins on must keep the instrument and the Audio FX")
        check(a.tracks.allSatisfy { $0.regions.isEmpty } && a.audioClips.isEmpty, "R PROJECT TEMPLATES: Clips off must leave no clips and no audio")
        check(a.tracks.allSatisfy { $0.automation.isEmpty } && a.tracks[0].automationMode == Track(name: "x", kind: .midi).automationMode,
              "R PROJECT TEMPLATES: Automation off must leave no lanes and the default mode")
        check(a.tracks.allSatisfy { !$0.recordArmed && $0.frozenClipID == nil }, "R PROJECT TEMPLATES: a template must never keep record arming or a freeze without its clips")
        check(a.view == nil, "R PROJECT TEMPLATES: a template must not keep where the song was left")

        // Everything off: tracks stay; mixer, plug-ins and tempo go back to a new song's.
        let none = TemplateOptions(includeMixer: false, includePlugins: false, includeTempo: false)
        let b = ProjectTemplateRule.strip(song, none, defaultInstrument: ms26)
        check(b.tracks.count == 3 && b.tempo == fresh.tempo && b.timeSignature == fresh.timeSignature && b.key == fresh.key && b.songTranspose == 0 && b.masterPitchSemitones == 0,
              "R PROJECT TEMPLATES: Tempo & Key off must give a new song's tempo, metre and key")
        check(b.tracks[0].faderDecibels == 0 && b.tracks[0].pan == 0 && !b.tracks[0].mute && b.tracks[0].sendLevels.allSatisfy { $0 == 0 }
              && b.monitorLevel == fresh.monitorLevel, "R PROJECT TEMPLATES: Mixer off must reset faders, pan, mutes and sends")
        check(b.tracks[0].instrument?.source == ms26 && b.tracks[0].rack == Rack() && b.tracks[0].midiRack == MidiRack(),
              "R PROJECT TEMPLATES: Plug-ins off must leave the default instrument on a MIDI track (never an empty slot) and no FX")
        check(b.tracks[1].instrument == nil, "R PROJECT TEMPLATES: Plug-ins off must not give an audio track an instrument")
        check(b.tracks[2].instrument?.source == .internalModule(typeID: "kit"), "R PROJECT TEMPLATES: a sequencer lane must keep its kit sound")

        // Clips without media: MIDI clips stay, audio clips and their files' entries go.
        let c = ProjectTemplateRule.strip(song, TemplateOptions(includeClips: true, includeAutomation: true), defaultInstrument: ms26)
        check(c.tracks[0].regions.count == 1 && c.tracks[1].regions.isEmpty && c.audioClips.isEmpty,
              "R PROJECT TEMPLATES: Clips without Media must keep MIDI clips and drop audio clips")
        check(c.tracks[0].automation.count == 2 && c.tracks[0].automationMode == .latch, "R PROJECT TEMPLATES: Automation on must keep every lane and the mode")
        // Media needs Clips.
        let m = ProjectTemplateRule.strip(song, TemplateOptions(includeClips: false, includeMedia: true), defaultInstrument: ms26)
        check(m.tracks.allSatisfy { $0.regions.isEmpty } && m.audioClips.isEmpty, "R PROJECT TEMPLATES: Media without Clips must keep nothing")
        // Everything on: audio clips and their takes stay, the unused audio entry goes.
        let all = TemplateOptions(includeClips: true, includeAutomation: true, includeMedia: true)
        let e = ProjectTemplateRule.strip(song, all, defaultInstrument: ms26)
        check(e.tracks[1].regions.count == 1 && Set(e.audioClips.map(\.name)) == ["a", "b"] && e.tracks[1].frozenClipID != nil,
              "R PROJECT TEMPLATES: Clips and Media on must keep audio clips, their takes and the freeze")
        // Plug-ins off drops automation of plug-in controls, keeps the mixer's.
        let f = ProjectTemplateRule.strip(song, TemplateOptions(includePlugins: false, includeAutomation: true), defaultInstrument: ms26)
        check(f.tracks[0].automation.map(\.target) == [.volume], "R PROJECT TEMPLATES: Plug-ins off must drop lanes of plug-in controls only")

        // A new song from a template: its own id and name.
        let t = ProjectTemplate(templateName: "My Studio Setup", options: d, project: a)
        let s1 = ProjectTemplateRule.start(t, name: "Untitled 3"), s2 = ProjectTemplateRule.start(t, name: "Untitled 4")
        check(s1.id != song.id && s1.id != s2.id && s1.name == "Untitled 3" && s1.tracks.map(\.name) == a.tracks.map(\.name),
              "R PROJECT TEMPLATES: a song from a template must have its own id and name and the template's tracks")

        // The file: the switches sit beside the name, with the keys asked for.
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let data = try? enc.encode(t), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            check(json["templateName"] as? String == "My Studio Setup" && json["includeMixer"] as? Bool == true && json["includePlugins"] as? Bool == true
                  && json["includeTempo"] as? Bool == true && json["includeClips"] as? Bool == false
                  && json["includeAutomation"] as? Bool == false && json["includeMedia"] as? Bool == false && json["project"] != nil,
                  "R PROJECT TEMPLATES: the template file must hold templateName and the six include switches at the top")
            check((try? dec.decode(ProjectTemplate.self, from: data)) == t, "R PROJECT TEMPLATES: a template must read back exactly")
        } else {
            check(false, "R PROJECT TEMPLATES: a template must encode")
        }
        let partial = Data(#"{"templateName":"Old","includeClips":true,"project":{}}"#.utf8)
        if let o = try? JSONDecoder().decode(TemplateOptions.self, from: partial) {
            check(o.includeClips && o.includeMixer && !o.includeMedia, "R PROJECT TEMPLATES: a missing switch must read as its default")
        } else {
            check(false, "R PROJECT TEMPLATES: switches must decode on their own")
        }

        // Names.
        check(ProjectTemplateRule.problem("") != nil && ProjectTemplateRule.problem(".x") != nil
              && ProjectTemplateRule.problem(String(repeating: "a", count: ProjectRename.maxLength + 1)) != nil
              && ProjectTemplateRule.problem("My Studio Setup") == nil, "R PROJECT TEMPLATES: template names follow the file rules")
        check(ProjectTemplateRule.replaces("my studio setup", stems: ["My Studio Setup", "Beats"]) == "My Studio Setup"
              && ProjectTemplateRule.replaces("New", stems: ["Beats"]) == nil, "R PROJECT TEMPLATES: a taken name must say which template it replaces")
        check(ProjectRename.firstFree(takenStems: []) == "Untitled" && ProjectRename.firstFree(takenStems: ["untitled"]) == "Untitled 2"
              && ProjectRename.firstFree(takenStems: ["Untitled", "Untitled 2", "Untitled 3"]) == "Untitled 4",
              "R PROJECT TEMPLATES: a new song must take the first free Untitled name")
        check(ProjectRename.copyProblem("Beat", current: "Beat", takenStems: ["Beat"])?.contains("this project") == true
              && ProjectRename.copyProblem("Other", current: "Beat", takenStems: ["Beat", "Other"]) != nil
              && ProjectRename.copyProblem("Beat 2", current: "Beat", takenStems: ["Beat"]) == nil
              && ProjectRename.copyProblem("Untitled", current: "Untitled", takenStems: []) == nil,
              "R PROJECT TEMPLATES: Save As must refuse the song's own and other projects' names")

        // The store: unlimited templates, one default, replace by name, delete.
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-TEMPLATES-\(UUID().uuidString)", isDirectory: true)
        let suite = "dawbreaker.templates.selftest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { check(false, "R PROJECT TEMPLATES: test defaults"); return }
        defer { try? fm.removeItem(at: folder); defaults.removePersistentDomain(forName: suite) }
        let store = ProjectTemplateStore(documents: folder, defaults: defaults)
        check(store.names().isEmpty && store.defaultName == nil, "R PROJECT TEMPLATES: no templates at first, new songs empty")
        for i in 1...25 { try? store.save(ProjectTemplate(templateName: "Setup \(i)", options: d, project: a)) }
        check(store.names().count == 25, "R PROJECT TEMPLATES: any number of templates must be kept")
        store.defaultName = "Setup 3"
        check(store.defaultName == "Setup 3", "R PROJECT TEMPLATES: a template must become the default")
        store.defaultName = "Setup 7"
        check(store.defaultName == "Setup 7" && !store.isDefault("Setup 3"), "R PROJECT TEMPLATES: only one template is the default at a time")
        try? store.save(ProjectTemplate(templateName: "setup 7", options: all, project: e))
        check(store.names().count == 25 && store.defaultName == "setup 7" && (try? store.load("setup 7"))?.options == all,
              "R PROJECT TEMPLATES: saving under a taken name must replace that template and keep it the default")
        store.delete("setup 7")
        check(store.names().count == 24 && store.defaultName == nil, "R PROJECT TEMPLATES: deleting the default must leave new songs empty")
        store.defaultName = "Setup 1"
        try? fm.removeItem(at: store.url(forName: "Setup 1"))
        check(store.defaultName == nil, "R PROJECT TEMPLATES: a default whose file is gone must read as none")
        check((try? store.load("Setup 2"))?.project == a, "R PROJECT TEMPLATES: a template must read back its song")
    }
}

@MainActor extension SelfTest {
    static func projectTemplateRegressions(_ check: (Bool, String) -> Void) {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-TEMPLATES-S-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        s.newProject(); s.renameProject("Beat"); s.addTrack(kind: .midi); s.save()
        check(s.project.name == "Beat", "R PROJECT TEMPLATES: setup")
        s.newProject()
        check(s.project.name == "Untitled" && s.project.tracks.isEmpty, "R PROJECT TEMPLATES: New Project with no default must start empty")
        s.newProject()
        check(s.project.name == "Untitled", "R PROJECT TEMPLATES: an unsaved Untitled has no file, so the name is still free")
        s.open(s.store.url(forName: "Beat"))
        let original = s.store.url(for: s.project), id = s.project.id, before = try? Data(contentsOf: original)
        s.addTrack(kind: .audio)

        check(s.saveProjectAs("Beat") != nil, "R PROJECT TEMPLATES: Save As under the song's own name must be refused")
        check(s.saveProjectAs("  Beat Copy ") == nil && s.project.name == "Beat Copy" && s.project.id != id,
              "R PROJECT TEMPLATES: Save As must open the copy under its name with its own id")
        let copy = s.store.url(for: s.project)
        check(fm.fileExists(atPath: copy.path) && (try? s.store.load(copy))?.tracks.count == 2,
              "R PROJECT TEMPLATES: the copy's file must hold the song as it was")
        check((try? Data(contentsOf: original)) == before, "R PROJECT TEMPLATES: the original file must be left as it was")
        s.undo()
        check(s.project.tracks.count == 1 && s.project.id != id && s.project.name == "Beat Copy",
              "R PROJECT TEMPLATES: undo after Save As must work on the copy, never become the original again")

        check(s.saveTemplate(named: "", options: TemplateOptions(), makeDefault: false) != nil, "R PROJECT TEMPLATES: an empty template name must be refused")
        check(s.saveTemplate(named: "My Studio Setup", options: TemplateOptions(), makeDefault: false) == nil
              && s.templates.names() == ["My Studio Setup"], "R PROJECT TEMPLATES: Save as Template must write the template")
        s.newProject(template: "My Studio Setup")
        check(s.project.name == "Untitled" && s.project.tracks.count == 1 && s.project.id != id,
              "R PROJECT TEMPLATES: a new project from a template must have its tracks under a free name")
        s.newProject(template: "")
        check(s.project.tracks.isEmpty, "R PROJECT TEMPLATES: Empty Project must start empty")
        check(fm.fileExists(atPath: s.templates.folder.path) && !s.store.listProjects().contains { $0.pathExtension != "dawbreaker" },
              "R PROJECT TEMPLATES: templates must stay out of the project list")
    }
}
