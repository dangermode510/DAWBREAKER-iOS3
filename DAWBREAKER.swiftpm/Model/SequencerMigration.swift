// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Songs saved with the old built-in drum machine
//
// Until 2026-11-13 DAWBREAKER had a drum machine instrument built in (type ID "danger.breakboss";
// its app's AUv3 "aumu/brbs/Tdgr" opened as it too, Stock/BuiltInApps.swift). It is gone: the Step
// Sequencer, with the same kits and patterns (Resources/DrumKits), is the app's drum machine.
//
// A song that used it opens with each such track turned into a Step Sequencer stack in its place
// (`ProjectStore.migrate`): the track becomes the stack's main (same name, colour, fader, pan,
// sends, output, Audio FX), its saved kit's sounds become the lanes, its saved pattern preset
// becomes their steps. Its MIDI clips come along as lane clips (each lane OFF with its clips,
// like after PIANO ROLL, so the song plays them):
//   ONE-SHOT  every note went to one pad: it lands on that pad's lane (the 808 keys on the 808 lane,
//             at their pitch).
//   LOOP      a note started the pattern: each clip becomes the pattern looped over that clip's span.
// When the saved kit isn't one the sequencer has, the track keeps its MIDI clips and opens with an
// empty Instrument slot. One neutral log line either way.

enum SequencerMigration {
    /// The old drum machine instrument's type ID.
    static let oldTypeID = "danger.breakboss"

    /// What the old instrument saved that the sequencer can use (its whole state was JSON; the rest is ignored).
    struct SavedDrums: Decodable {
        var kitID: String?
        var presetName: String?
        /// 0 = ONE-SHOT, 1 = LOOP (the default).
        var playMode: Int?
        var midiMap: String?
        var midiCustomNotes: [Int]?

        /// Pads 1–12 on C1 up, the usual pad layout.
        static let standardNotes = Array(36...47)

        /// The note each pad played on (index = pad).
        var padNotes: [Int] {
            switch midiMap {
            case "mpcClassic": return [37, 36, 42, 82, 40, 38, 46, 44, 48, 47, 45, 43]   // names-check: saved raw value
            case "custom":
                if let custom = midiCustomNotes, custom.count == DrumPad.allCases.count { return custom }
                return Self.standardNotes
            default: return Self.standardNotes
            }
        }

        var oneShot: Bool { playMode == 0 }

        /// The pattern bank's pattern for the preset name (saved names may carry a "BK " prefix the bank drops).
        var pattern: DrumPattern? {
            guard let raw = presetName else { return nil }
            let name = raw.replacingOccurrences(of: #"\bBK\b\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces).uppercased()
            guard !name.isEmpty, name != "INIT" else { return nil }
            return DrumKitLibrary.patterns.first { $0.name.uppercased() == name }
        }
    }

    /// The 808 keys: C2 to C5, C3 at the sound's own pitch.
    static let bassKeys = 48...84
    static let bassRoot = 60

    /// The lane a ONE-SHOT note played, and its pitch on that lane (nil: a note no pad or key played).
    static func lanePitch(note: Int, padNotes: [Int], lanes: [DrumPad: Int]) -> (pad: DrumPad, pitch: Int)? {
        if let i = padNotes.firstIndex(of: note), let pad = DrumPad(rawValue: i), let root = lanes[pad] { return (pad, root) }
        if bassKeys.contains(note), let root = lanes[.bass808] { return (.bass808, min(127, max(0, root + note - bassRoot))) }
        return nil
    }
}

extension Project {
    /// Every track that used the old drum machine becomes a Step Sequencer stack (see above).
    /// Runs while a song opens, before the rule that empties slots this build has no plug-in for.
    mutating func migrateOldDrumMachines() {
        // The app's AUv3 first becomes the old built-in, with the same state (Stock/BuiltInApps.swift).
        for i in tracks.indices { tracks[i].instrument = tracks[i].instrument.map { BuiltInApps.builtIn($0) } }
        let old = tracks.filter { $0.instrument?.source.internalTypeID == SequencerMigration.oldTypeID }.map(\.id)
        for id in old {
            guard let i = tracks.firstIndex(where: { $0.id == id }) else { continue }
            sequencerStack(fromOldDrumsAt: i)
        }
    }

    /// Turns the track at `index` into a stack (or, when its kit can't be found, a plain track
    /// with an empty Instrument slot).
    private mutating func sequencerStack(fromOldDrumsAt index: Int) {
        let old = tracks[index]
        let saved = old.instrument?.auState.flatMap { try? JSONDecoder().decode(SequencerMigration.SavedDrums.self, from: $0) }
        guard let kit = DrumKitLibrary.kit(saved?.kitID) else {
            tracks[index].instrument = nil
            NSLog("DAWBREAKER: a track used a drum machine no longer in the app; its kit isn't in the Step Sequencer, so it opens with an empty Instrument slot and its MIDI clips")
            return
        }
        var main = old
        main.kind = .bus
        main.stackKind = .summing
        main.stackCollapsed = false
        main.icon = "square.grid.4x3.fill"
        main.instrument = nil
        main.midiRack = MidiRack()
        main.regions = []
        main.recordArmed = false
        main.frozenClipID = nil
        main.internalMidiIn = nil
        main.midiInputDevice = nil
        main.midiInputChannel = nil
        main.articulation = nil
        // The instrument's own automation lanes go with it.
        if let instance = old.instrument?.instanceID {
            main.automation.removeAll { lane in
                if case .parameter(let id, _) = lane.target { return id == instance }
                return false
            }
        }
        var settings = BeatSequencer(steps: 32)
        settings.kitID = kit.id
        let pattern = saved?.pattern
        if let pattern {
            settings.patternName = pattern.name
            let swing = BeatGrid.swingFraction(mpcPercent: pattern.swing)
            settings.swingOn = swing > 0.001
            if settings.swingOn { settings.swing = swing }
        }
        main.sequencer = settings

        var lanes = SequencerLanes.kitLanes(kit, mainID: main.id, firstColor: 1)
        guard !lanes.isEmpty else {
            tracks[index].instrument = nil
            NSLog("DAWBREAKER: a track used a drum machine no longer in the app; its kit's sounds couldn't be read, so it opens with an empty Instrument slot and its MIDI clips")
            return
        }
        for l in lanes.indices {
            let pad = lanes[l].seqLane?.pad
            let root = Session.laneRoot(lanes[l])
            Session.writeLane(&lanes[l], settings: settings) { notes, _ in
                pattern.map { SequencerLanes.part($0, pad: pad, notes: notes, steps: settings.steps, root: root) } ?? []
            }
        }
        let clips = old.regions.filter { $0.kind == .midi }
        if !clips.isEmpty {
            if saved?.oneShot == true { Project.addHits(clips, padNotes: saved?.padNotes ?? SequencerMigration.SavedDrums.standardNotes, to: &lanes) }
            else { Project.addLoops(clips, settings: settings, to: &lanes) }
        }
        tracks[index] = main
        tracks.insert(contentsOf: lanes, at: index + 1)
        normalizeStacks()
        NSLog("DAWBREAKER: a drum machine track opened as a Step Sequencer stack with %ld lanes", lanes.count)
    }

    /// ONE-SHOT clips: each clip's notes split by pad onto the lanes (a lane OFF with its clips).
    private static func addHits(_ clips: [Region], padNotes: [Int], to lanes: inout [Track]) {
        var roots: [DrumPad: Int] = [:]
        for lane in lanes { if let pad = lane.seqLane?.pad { roots[pad] = Session.laneRoot(lane) } }
        for clip in clips {
            var split: [DrumPad: [MidiNote]] = [:]
            for note in clip.notes {
                guard let hit = SequencerMigration.lanePitch(note: note.pitch, padNotes: padNotes, lanes: roots) else { continue }
                var n = note
                n.pitch = hit.pitch
                split[hit.pad, default: []].append(n)
            }
            for l in lanes.indices {
                guard let pad = lanes[l].seqLane?.pad, let notes = split[pad], !notes.isEmpty else { continue }
                var r = clip
                r.id = UUID()
                r.name = lanes[l].name
                r.notes = notes
                r.controls = []
                r.midiTakes = []
                handOver(r, to: &lanes[l])
            }
        }
    }

    /// LOOP clips: the pattern looped over each clip's span, on every lane the pattern plays.
    private static func addLoops(_ clips: [Region], settings s: BeatSequencer, to lanes: inout [Track]) {
        for l in lanes.indices {
            let notes = Project.lanePattern(lanes[l], settings: s)
            guard !notes.isEmpty else { continue }
            for clip in clips {
                var r = BeatGrid.clip(name: lanes[l].name, notes: notes, settings: s, at: clip.startBeats)
                r.lengthBeats = clip.lengthBeats
                r.looped = true
                r.loopLengthBeats = s.patternLengthBeats
                r.muted = clip.muted
                handOver(r, to: &lanes[l])
            }
        }
    }

    /// A clip goes onto a lane the way PIANO ROLL hands one over: the arrangement has the lane's
    /// track (its clips play in Song Mode; the lamp stays on for Pattern Mode).
    private static func handOver(_ clip: Region, to lane: inout Track) {
        lane.regions.append(clip)
        var l = lane.seqLane ?? BeatLane()
        l.clipIDs = (l.clipIDs ?? []) + [clip.id]
        l.overrides = false
        lane.seqLane = l
    }
}
