// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Settings window (2026-11-03): App Settings and Project Settings
//
// One check per setting that changes how the app behaves, without a screen or audio device.

@MainActor extension SelfTest {
    static func settingsRegressions(_ check: (Bool, String) -> Void) {
        // This Build › What's New: the bundled changelog reads as one entry per "## " title, bullets kept.
        let wn = BuildInfo.parse("## Fix A (2026-11-06)\n- one\n- two\n\n## Fix B\nplain line\n")
        check(wn.count == 2 && wn[0].title == "Fix A (2026-11-06)" && wn[0].lines == ["• one", "• two"]
              && wn[1].title == "Fix B" && wn[1].lines == ["plain line"] && BuildInfo.parse("no titles").isEmpty
              && BuildInfo.label.hasPrefix("Version "),
              "SETTINGS THIS BUILD: What's New must split the changelog into its entries, and the build label must read Version x (build n)")
        // Count-in: None, 1–4 bars, 1/4 … 16/4; lengths follow the time signature.
        check(CountIn(bars: 2, beats: 0).lengthBeats(beatsPerBar: 4) == 8 && CountIn(bars: 0, beats: 3).lengthBeats(beatsPerBar: 4) == 3
              && CountIn.none.lengthBeats(beatsPerBar: 4) == 0 && CountIn.barChoices.count == 4 && CountIn.beatChoices.count == 16
              && CountIn(bars: 0, beats: 3).label == "3/4" && CountIn(bars: 1, beats: 0).label == "1 Bar" && CountIn.none.label == "None",
              "SETTINGS COUNT-IN: None, 1–4 bars and 1/4 … 16/4 with the right lengths and names")
        check(ProjectSettings().countIn == CountIn(bars: 1, beats: 0) && Project.new().settings.countIn == CountIn(bars: 1, beats: 0),
              "SETTINGS COUNT-IN: new projects start with COUNT IN on at 1 Bar")

        // Metronome: groups (4/4 → beat 3; 6/8 → beat 4; 7/8 → 3+2+2) and which event clicks.
        check(MetronomeConfig.groupStarts(beatsPerBar: 4) == [2] && MetronomeConfig.groupStarts(beatsPerBar: 6) == [3]
              && MetronomeConfig.groupStarts(beatsPerBar: 7) == [3, 5] && MetronomeConfig.groupStarts(beatsPerBar: 5) == [3]
              && MetronomeConfig.groupStarts(beatsPerBar: 3).isEmpty,
              "SETTINGS METRONOME: beat groups must start on beat 3 in 4/4, beat 4 in 6/8, beats 4 and 6 in 7/8")
        var mc = MetronomeConfig.make(MetronomeSettings(), beatsPerBar: 4)
        check(mc.event(atStep: 0, beatsPerBar: 4) == .bar && mc.event(atStep: 4, beatsPerBar: 4) == .beat
              && mc.event(atStep: 8, beatsPerBar: 4) == .group && mc.event(atStep: 1, beatsPerBar: 4) == nil
              && mc.event(atStep: 16, beatsPerBar: 4) == .bar,
              "SETTINGS METRONOME: Bar on the downbeat, Group on beat 3, Beat elsewhere, no 16ths with Division off")
        mc.divisionOn = true
        mc.barOn = false
        check(mc.event(atStep: 1, beatsPerBar: 4) == .division && mc.event(atStep: 0, beatsPerBar: 4) == .beat,
              "SETTINGS METRONOME: Division clicks the 16ths; with Bar off the downbeat clicks as a Beat")
        let defaults = MetronomeConfig.make(MetronomeSettings(), beatsPerBar: 4)
        check(abs(defaults.barHz - 783.99) < 0.1 && abs(defaults.beatHz - 523.25) < 0.1 && defaults.barLevel == 1
              && abs(defaults.volume - 0.6561) < 0.001 && abs(defaults.tone - 0.33) < 0.001,
              "SETTINGS METRONOME: note → pitch (G5, C5), velocity → level, volume and tone from the settings")
        do {
            let click = MetronomeClick()
            click.prepare(sampleRate: 48000)
            let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
            defer { l.deallocate(); r.deallocate() }
            click.render(frames: 256, tone: 0.33, volume: 1, left: l, right: r)
            var silent = true
            for i in 0..<256 where l[i] != 0 { silent = false }
            click.schedule(frame: 10, hz: 784, level: 1)
            click.render(frames: 256, tone: 0.33, volume: 1, left: l, right: r)
            var peak: Float = 0
            for i in 0..<256 { peak = max(peak, abs(l[i])) }
            check(silent && peak > 0.05 && l[5] == 0 && click.isBusy, "SETTINGS METRONOME: a scheduled click sounds at its frame, silence otherwise")
        }

        // Tuning: Tune moves A; scales retune notes; other instruments get a bend offset.
        let savedTuning = (0..<128).map { Tuning.table[$0] }, savedBend = Tuning.bendOffset
        Tuning.apply(TuningSettings(cents: 0, scale: .equalTempered), root: 0)
        let at440 = Tuning.frequency(69) == 440 && abs(Tuning.frequency(60) - 261.6256) < 0.001 && Tuning.bendOffset == 0
        Tuning.apply(TuningSettings(cents: 50, scale: .equalTempered), root: 0)
        let up = abs(Tuning.frequency(69) - 452.893) < 0.01 && Tuning.bendOffset == 2048
        Tuning.apply(TuningSettings(cents: 0, scale: .justMajor), root: 9)       // A major, just
        let just = Tuning.frequency(69) == 440 && abs(Tuning.frequency(73) - 550) < 0.01          // C#: a pure 5/4 third
        for n in 0..<128 { Tuning.table[n] = savedTuning[n] }
        Tuning.bendOffset = savedBend
        check(at440 && up && just, "SETTINGS TUNING: 0 ct = A 440, +50 ct = 452.9 Hz and a 2048 bend, Just Major makes a pure third")
        check(InstrumentScale.allCases.allSatisfy { $0.cents.count == 12 && $0.cents[0] == 0 }
              && (0..<12).allSatisfy { InstrumentScale.equalTempered.offsetCents(pitch: $0, root: 0) == 0 },
              "SETTINGS TUNING: every scale has 12 degrees from the root; Equal Tempered moves nothing")

        // MIDI input: clock bytes reach the follower without breaking the notes around them.
        do {
            var parser = MIDIByteParser()
            var system: [MIDIMessage] = []
            let notes = parser.consume([0x90, 60, 0xF8, 100, 0xFA, 0xF2, 0x10, 0x01, 0x80, 60, 0]) { system.append($0) }
            check(notes == [MIDIMessage(status: 0x90, data1: 60, data2: 100), MIDIMessage(status: 0x80, data1: 60, data2: 0)]
                  && system == [MIDIMessage(status: 0xF8, data1: 0, data2: 0), MIDIMessage(status: 0xFA, data1: 0, data2: 0),
                                MIDIMessage(status: 0xF2, data1: 0x10, data2: 0x01)],
                  "SETTINGS SYNC: MIDI clock, Start and Song Position reach the follower; notes around them stay whole")
        }
        check(abs(MIDIClockFollower.tempo(secondsPerTick: 60.0 / (120 * 24)) - 120) < 1e-9,
              "SETTINGS SYNC: 24 clock ticks per beat at 120 BPM read as 120 BPM")
        check(BarPosition(bar: 2, beat: 1, division: 1, tick: 1).beats(beatsPerBar: 4) == 4
              && BarPosition(bar: 1, beat: 2, division: 3, tick: 1).beats(beatsPerBar: 4) == 1.5
              && BarPosition(bar: 0, beat: 9, division: 9, tick: 999).clamped(beatsPerBar: 4) == BarPosition(bar: 1, beat: 4, division: 4, tick: 240),
              "SETTINGS SYNC: Clock Start bar positions turn into beats and stay in range")

        // Articulation remote keys: 12 keys from the octave offset, on the chosen channel.
        let remote = ArticulationRemote(on: true, channel: 2, octaveOffset: 1)
        check(remote.isRemoteKey(12, channel: 1) && remote.isRemoteKey(23, channel: 1) && !remote.isRemoteKey(24, channel: 1)
              && !remote.isRemoteKey(12, channel: 0) && !ArticulationRemote(on: false).isRemoteKey(0, channel: 0)
              && ArticulationRemote(on: true, channel: 0, octaveOffset: 0).isRemoteKey(5, channel: 9),
              "SETTINGS ARTICULATION: remote keys are the 12 notes from the octave offset, on the chosen channel (All = any)")

        // View › MIDI Data › Display as.
        check(MIDIValueDisplay.midi1.text(100) == "100" && MIDIValueDisplay.fine.text(100) == "100.0" && MIDIValueDisplay.percent.text(127) == "100 %"
              && MIDIValueDisplay.percent.text(0) == "0 %",
              "SETTINGS VIEW: velocity reads as 100, 100.0 or a percentage")

        // Recording formats.
        check(!RecordingBitDepth.b32Float.available(for: .aiff) && RecordingBitDepth.b32Float.available(for: .wave)
              && RecordingFileType.wave.fileExtension == "wav" && RecordingFileType.aiff.fileExtension == "aif" && RecordingFileType.caf.fileExtension == "caf",
              "SETTINGS RECORDING: WAVE / AIFF / CAF files; no 32-bit float in AIFF")
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-Settings-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            var ok = true
            for type in RecordingFileType.allCases {
                for depth in RecordingBitDepth.allCases where depth.available(for: type) {
                    let url = folder.appendingPathComponent("t\(depth.rawValue).\(type.fileExtension)")
                    guard let w = RecordingWriter(url: url, sampleRate: 48000, startFrame: 0, bitDepth: depth.rawValue, isFloat: depth.isFloat) else { ok = false; continue }
                    var buf = [Float](repeating: 0.25, count: 512)
                    buf.withUnsafeMutableBufferPointer { p in w.append(p.baseAddress!, p.baseAddress!, count: 512) }
                    w.finish()
                    if AudioClipStore.describe(url)?.frames != 512 { ok = false }
                }
            }
            check(ok, "SETTINGS RECORDING: every file type and bit depth writes a take that reads back")
        }

        // Automation › Move Track Automation with Regions.
        check(Session.isRegionMove("Move region") && Session.isRegionMove("Move 3 regions") && Session.isRegionMove("Nudge regions")
              && !Session.isRegionMove("Move automation") && !Session.isRegionMove("Remove effect"),
              "SETTINGS AUTOMATION: region moves are recognised, other edits are not")
        do {
            var p = Project.new()
            var t = Track(name: "A", kind: .audio)
            let r = Region(kind: .audio, name: "R", startBeats: 4, lengthBeats: 4)
            t.regions = [r]
            t.automation = [AutomationLane(target: .volume, points: [AutomationPoint(beat: 5, value: 0.2), AutomationPoint(beat: 10, value: 0.9),
                                                                    AutomationPoint(beat: 20, value: 0.5)])]
            p.tracks = [t]
            var after = p
            after.tracks[0].regions[0].startBeats = 8
            let moved = Session.automationFollowingRegions(from: p, to: after)
            let beats = moved?.tracks[test: 0]?.automation[test: 0]?.points.map(\.beat) ?? []
            check(beats == [9, 20], "SETTINGS AUTOMATION: a moved region takes its automation (5 → 9) and replaces what was in its new span")
            var trimmed = p
            trimmed.tracks[0].regions[0].lengthBeats = 2
            check(Session.automationFollowingRegions(from: p, to: trimmed) == nil, "SETTINGS AUTOMATION: a trim is not a move")
            // Across tracks: the volume lane goes along; a plug-in lane stays behind.
            var u = Track(name: "B", kind: .audio)
            u.automation = []
            p.tracks.append(u)
            p.tracks[0].automation.append(AutomationLane(target: .parameter(instance: UUID(), id: "x"), points: [AutomationPoint(beat: 6, value: 1)]))
            var across = p
            let region = across.tracks[0].regions.removeFirst()
            across.tracks[1].regions = [region]
            let cross = Session.automationFollowingRegions(from: p, to: across)
            let bLanes = cross?.tracks[test: 1]?.automation ?? []
            check(bLanes.count == 1 && bLanes[test: 0]?.target == .volume && bLanes[test: 0]?.points.map(\.beat) == [5]
                  && cross?.tracks[0].automation[1].points.count == 1,
                  "SETTINGS AUTOMATION: moving to another track takes volume / pan / send lanes, plug-in lanes stay")
        }

        // Flex: Trim Start finds the first downbeat after silence.
        do {
            let rate = 22050.0
            var x = [Float](repeating: 0, count: Int(rate * 2))
            for k in 0..<4 {
                let at = Int(rate * (0.5 + Double(k) * 0.375))
                for i in 0..<400 where at + i < x.count { x[at + i] = Float(sin(Double(i) * 0.3)) * Float(1 - Double(i) / 400) }
            }
            let first = Session.firstDownbeatSeconds(x, sampleRate: rate) ?? -1
            check(abs(first - 0.5) < 0.04 && Session.firstDownbeatSeconds([Float](repeating: 0, count: 44100), sampleRate: rate) == nil,
                  "SETTINGS FLEX: Trim Start of New Regions finds the first downbeat (0.5 s), nothing in silence")
            check(!FlexMode.flexOff.flexOn && FlexMode.flexOnSmartTempoOn.smartTempo && !FlexMode.flexOnSmartTempoOff.smartTempo
                  && FlexMode.alignBarsAndBeats.alignsBars && FlexMode.alignBarsAndBeats.alignsBeats && !FlexMode.alignBars.alignsBeats,
                  "SETTINGS FLEX: the five Flex & Smart Tempo modes mean what their names say")
        }

        // Project settings travel with the project; old projects open with the defaults.
        do {
            var p = Project.new()
            p.settings.countIn = CountIn(bars: 0, beats: 3)
            p.settings.metronome.tone = 70
            p.settings.tuning.cents = -12.5
            p.settings.clockDestinations["Out"] = ClockDestination(clock: true, delayMilliseconds: -20, pdc: true)
            p.tracks = [Track(name: "KEYS", kind: .midi)]
            p.tracks[0].articulation = TrackArticulation(midiRemote: true, channel: 3, octaveOffset: 2, currentKey: 26)
            let data = try? JSONEncoder().encode(p)
            let back = data.flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
            check(back?.settings == p.settings && back?.tracks[0].articulation == p.tracks[0].articulation,
                  "SETTINGS SAVE: project settings and per-track articulation survive save and open")
            var json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            json["settings"] = nil
            let old = (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? JSONDecoder().decode(Project.self, from: $0) }
            check(old?.settings == ProjectSettings(), "SETTINGS SAVE: a project saved before Settings opens with the default settings")
        }

        // Session: count-in toggle, settings are not undo steps, selection links, overlap modes.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SettingsSession-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        s.edit("Tracks") { $0.tracks = [Track(name: "A", kind: .midi), Track(name: "B", kind: .midi)] }
        s.history.clear()
        s.setCountIn(CountIn(bars: 0, beats: 3))
        s.countInOn = false
        let off = s.countIn
        s.countInOn = true
        check(off.isNone && s.countIn == CountIn(bars: 0, beats: 3) && !s.history.canUndo && s.project.tracks.count == 2,
              "SETTINGS COUNT-IN: the COUNT IN key turns it off and back on to the last length; not an undo step")
        s.setCountIn(.none)
        if let id = s.project.tracks.first?.id {
            s.setTempo(97)
            s.updateSettings { $0.metronome.volume = 40 }
            s.undo()
            check(s.project.tempo != 97 && s.project.settings.metronome.volume == 40,
                  "SETTINGS UNDO: undo takes back edits but keeps the project settings")
            // Selection links.
            let app = AppSettings.shared
            let saved = (app.selectRegionsOnTrackSelection, app.selectTrackOnRegionSelection)
            let a = Region(kind: .midi, name: "A", startBeats: 0, lengthBeats: 4), b = Region(kind: .midi, name: "B", startBeats: 8, lengthBeats: 4)
            s.edit("Regions") { p in p.update(id) { $0.regions = [a, b] } }
            app.selectRegionsOnTrackSelection = true
            s.selectedRegionID = nil
            s.selectTrackFromHeader(id)
            let both = s.selectedRegionIDs == [a.id, b.id] && (s.selectedRegionID == a.id || s.selectedRegionID == b.id)
            app.selectRegionsOnTrackSelection = false
            s.selectedRegionID = nil
            s.selectTrackFromHeader(id)
            let none = s.selectedRegionID == nil
            check(both && none, "SETTINGS SELECTION: a track header selects all its regions only with Select Regions on Track Selection on")
            if s.project.tracks.count > 1 {
                let other = s.project.tracks[1].id
                s.select(other)
                app.selectTrackOnRegionSelection = false
                s.selectTrackForRegion(id)
                s.selectedRegionID = a.id
                let stays = s.selectedChannelID == other && s.editorTrackID == id
                app.selectTrackOnRegionSelection = true
                s.selectTrackForRegion(id)
                check(stays && s.selectedChannelID == id,
                      "SETTINGS SELECTION: picking a region selects its track only with Select Track on Region Selection on (the editor follows it either way)")
                // Selecting another track moves the Editors pane to it (a region picked on the
                // old track is let go), and the plug-in window follows to the same place.
                s.selectedRegionID = a.id
                s.select(other)
                check(s.selectedRegionID == nil && s.editorTrackID == other,
                      "FOLLOW SELECTION: selecting another track moves the audio / MIDI editor to that track")
                var withSynth = Track(name: "A", kind: .midi), withFX = Track(name: "B", kind: .midi)
                let empty = Track(name: "C", kind: .audio)
                withSynth.instrument = InstrumentSlot(source: .internalModule(typeID: "danger.ms26"))
                withFX.midiRack.slots[2] = MidiSlot(source: .internalModule(typeID: "danger.arp"))
                check(Session.followingPlugin(on: withSynth, like: .audioFX(3)) == withSynth.instrument?.instanceID
                      && Session.followingPlugin(on: withFX, like: .midiFX(2)) == withFX.midiRack.slots[2]?.instanceID
                      && Session.followingPlugin(on: withFX, like: .instrument) == withFX.midiRack.slots[2]?.instanceID
                      && Session.followingPlugin(on: empty, like: .instrument) == nil,
                      "FOLLOW SELECTION: the plug-in window shows the new track's plug-in in the same place, else its instrument, else its first effect")
            }
            app.selectRegionsOnTrackSelection = saved.0
            app.selectTrackOnRegionSelection = saved.1
            // Only load plug-ins needed: a deferred track loads them once it is selected.
            s.engine.deferredPluginTracks = [id]
            s.select(id)
            check(!s.engine.deferredPluginTracks.contains(id), "SETTINGS GENERAL: a track whose plug-ins wait loads them when selected")
        }
        // Metronome output pairs and the sample-rate list.
        check(SampleRateChoice.allCases.map(\.label) == ["44.1 kHz", "48 kHz", "88.2 kHz", "96 kHz"] && SampleRateChoice.label(hz: 44100) == "44.1 kHz",
              "SETTINGS AUDIO: sample rates read 44.1 / 48 / 88.2 / 96 kHz")
    }
}
