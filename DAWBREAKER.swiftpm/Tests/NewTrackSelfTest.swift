// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Create New Track (Model/NewTrackPlan.swift, Model/Session+NewTracks.swift), R NEW TRACK
//
// The pure rules (`run`, also on Linux: tools/newtrack/check.sh): Number of Tracks takes any count
// from 1 up with no upper limit, audio inputs (Mono / Stereo, Ascending), names numbered on.
// `newTrackRegressions` runs them through a Session: 4 and 100 tracks in one undo step, MS26 in
// every new MIDI track, the options reaching the tracks.

enum NewTrackSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Both developer carousels share the same indexed search and folder rules.
        let fxCache = NewTrackCarousel.SearchCache()
        let fxNames = fxCache.names(developers: ["Danger Audio", "Other Maker"],
                                    apps: [["FORMANT", "PITCHLINE"], ["Formant Doubler"]],
                                    keywords: [["vocal timbre character", "formant vocal correction"], [""]])
        check(NewTrackCarousel.search("formant", in: fxNames)?.first == .app(0, 0),
              "R FX CAROUSEL: exact effect name beats matching search tags")
        check(NewTrackCarousel.search("danger timbre", in: fxNames) == [.app(0, 0)],
              "R FX CAROUSEL: developer and effect tags can be combined")
        check(NewTrackCarousel.search("other maker", in: fxNames) == [.app(1, 0)],
              "R FX CAROUSEL: developer search includes AUv3 effects")
        let refreshed = fxCache.names(developers: ["Danger Audio"], apps: [["FORMANT"]],
                                      keywords: [["voice character"]])
        check(NewTrackCarousel.search("timbre", in: refreshed) == [] &&
              NewTrackCarousel.search("character", in: refreshed) == [.app(0, 0)],
              "R FX CAROUSEL: cached tags update when the list changes")

        // Number of Tracks.
        check(NewTrackCount.value("1") == 1 && NewTrackCount.value("4") == 4 && NewTrackCount.value("100") == 100,
              "R NEW TRACK: the field makes as many tracks as typed (1, 4, 100)")
        check(NewTrackCount.value("2500") == 2500 && NewTrackCount.value("100000") == 100000,
              "R NEW TRACK: no upper limit on the number of tracks")
        check(NewTrackCount.value("") == 1 && NewTrackCount.value("0") == 1 && NewTrackCount.value("000") == 1,
              "R NEW TRACK: an empty or zero field makes one track")
        check(NewTrackCount.sanitize("1a2-3 ") == "123" && NewTrackCount.sanitize("007") == "7" && NewTrackCount.sanitize("٣") == "",
              "R NEW TRACK: the field keeps plain digits only, without leading zeros")
        check(NewTrackCount.value(String(repeating: "9", count: 40)) > 1_000_000,
              "R NEW TRACK: a very long number still reads as a huge count, never 1 or a crash")
        check(NewTrackCount.step("1", by: -1) == "1" && NewTrackCount.step("1", by: 1) == "2" && NewTrackCount.step("100", by: 1) == "101",
              "R NEW TRACK: − never goes below 1, + adds one with no ceiling")
        check(NewTrackCount.step(String(Int.max), by: 1) == String(Int.max), "R NEW TRACK: + at the largest count stays put")

        // The instrument carousel (Model/NewTrackCarousel.swift).
        typealias C = NewTrackCarousel
        let devs = C.developers(own: ["MS26", "CHAMBER"], others: [C.Developer(name: "Alpha", apps: ["A1", "A2", "A3"]),
                                                                  C.Developer(name: "Bravo", apps: ["B1"]),
                                                                  C.Developer(name: "Empty", apps: []),
                                                                  C.Developer(name: "danger audio", apps: ["X"])])
        check(devs.map(\.name) == ["Danger Audio", "Alpha", "Bravo"],
              "R NEW TRACK: the carousel lists Danger Audio first, then the developers in order, none empty or twice")
        check(C.developers(own: [String](), others: [C.Developer(name: "Alpha", apps: ["A1"])]).map(\.name) == ["Alpha"],
              "R NEW TRACK: no Danger Audio card when it has no instruments")
        let counts = devs.map(\.apps.count)
        check(C.cards(appCounts: counts, open: nil) == [.folder(0), .folder(1), .app(2, 0)],
              "R NEW TRACK: several-app developers are one folder card, a one-app developer is its app's card")
        check(C.cards(appCounts: counts, open: 1) == [.folder(0), .app(1, 0), .app(1, 1), .app(1, 2), .app(2, 0)],
              "R NEW TRACK: an open developer splits into one card per app, in place")
        check(C.cards(appCounts: counts, open: 2) == C.cards(appCounts: counts, open: nil),
              "R NEW TRACK: a one-app developer has nothing to split")
        check(C.toggled(open: nil, tapped: 1) == 1 && C.toggled(open: 0, tapped: 1) == 1 && C.toggled(open: 1, tapped: 1) == nil,
              "R NEW TRACK: one developer open at a time; its ✕ folds it back")
        check(C.developerShowing(app: (1, 2), appCounts: counts) == 1 && C.developerShowing(app: (2, 0), appCounts: counts) == nil
              && C.developerShowing(app: nil, appCounts: counts) == nil && C.developerShowing(app: (9, 0), appCounts: counts) == nil,
              "R NEW TRACK: the developer holding a pick is found, lone apps and unknown picks need none")
        check(C.jumps(["Danger Audio", "Alpha", "apex", "Bravo", "Élan", "4Pockets"]).map(\.key) == ["★", "A", "B", "E", "#"]
              && C.jumps(["Danger Audio", "Alpha", "Bravo"]).map(\.developer) == [0, 1, 2],
              "R NEW TRACK: the A to Z row has ★ for Danger Audio and each letter once, at its first developer")
        check(C.initial("synth one") == "S" && C.initial("  #9 Bass") == "9" && C.initial("…") == "?",
              "R NEW TRACK: a lettered tile shows the name's first letter or digit")
        check(C.hue("Synth A") == C.hue("synth a") && C.hue("Synth A") != C.hue("Synth B") && (0..<1).contains(C.hue("Synth A")),
              "R NEW TRACK: a lettered tile's colour is the same every time for a name, different between names")
        let makers = ["Danger Audio", "Alpha Sound", "Bravo"]
        let apps = [["MS26", "Q-Sampler"], ["Bass Station", "Pad Synth", "Sampler One"], ["Synth"]]
        check(C.search("", developers: makers, apps: apps) == nil && C.search("   ", developers: makers, apps: apps) == nil,
              "R NEW TRACK: an empty search leaves the row as it is")
        check(C.search("pad", developers: makers, apps: apps) == [.app(1, 1)],
              "R NEW TRACK: search finds an app inside a folded developer, as its own card")
        check(C.search("alpha", developers: makers, apps: apps) == [.app(1, 0), .app(1, 1), .app(1, 2)],
              "R NEW TRACK: searching a developer's name lists every one of its apps, in order")
        check(C.search("sampler", developers: makers, apps: apps) == [.app(1, 2), .app(0, 1)],
              "R NEW TRACK: every app matching the search is listed, a name starting with it first")
        check(C.search("synth", developers: makers, apps: apps)?.first == .app(2, 0),
              "R NEW TRACK: the exact name comes before names that only hold the word")
        check(C.search("SAMPLER", developers: makers, apps: apps) == C.search("sámpler", developers: makers, apps: apps),
              "R NEW TRACK: search ignores case and accents")
        let folded = { (t: String) in Array(LibrarySearchRank.fold(t).utf8) }
        check(["Pad Synth", "Synth", "Bass Station", "pad", "x"].allSatisfy { name in
                  [["synth"], ["pad", "synth"], ["alpha"], ["station"], ["ad"]].allSatisfy { t in
                      C.score(title: folded(name), keywords: folded("Alpha Sound"), terms: t.map(folded), whole: folded(t.joined(separator: " ")))
                          == LibrarySearchRank.score(title: LibrarySearchRank.fold(name), keywords: LibrarySearchRank.fold("Alpha Sound"), terms: t) } },
              "R NEW TRACK: the carousel's search ranks exactly as the Library's search")
        check(C.search("alpha bass", developers: makers, apps: apps) == [.app(1, 0)] && C.search("zzz", developers: makers, apps: apps) == [],
              "R NEW TRACK: every typed word must match; no match gives an empty row")

        // Audio inputs.
        let stereo = NewTrackInputs.plan(count: 3, format: .stereo, first: .left, ascending: true, deviceChannels: 2)
        check(stereo == [.stereo, .stereo, .stereo], "R NEW TRACK: Stereo gives every track Input 1-2")
        check(NewTrackInputs.plan(count: 3, format: .mono, first: .right, ascending: false, deviceChannels: 2) == [.right, .right, .right],
              "R NEW TRACK: Mono without Ascending gives every track the picked input")
        check(NewTrackInputs.plan(count: 5, format: .mono, first: .left, ascending: true, deviceChannels: 2) == [.left, .right, .left, .right, .left],
              "R NEW TRACK: Ascending steps one input per track, back to Input 1 after the last")
        check(NewTrackInputs.plan(count: 3, format: .mono, first: .right, ascending: true, deviceChannels: 2) == [.right, .left, .right],
              "R NEW TRACK: Ascending starts from the picked input")
        check(NewTrackInputs.plan(count: 3, format: .mono, first: .right, ascending: true, deviceChannels: 1) == [.left, .left, .left],
              "R NEW TRACK: a one-channel mic gives every mono track Input 1")
        check(NewTrackInputs.plan(count: 2, format: .mono, first: .left, ascending: true, deviceChannels: 0) == [.left, .right],
              "R NEW TRACK: with the input off both inputs are offered")
        check(NewTrackInputs.plan(count: 100, format: .mono, first: .left, ascending: true, deviceChannels: 2).count == 100,
              "R NEW TRACK: one input per track, however many")
        check(!NewTrackInputs.ascendingMatters(count: 1, format: .mono, deviceChannels: 2)
              && !NewTrackInputs.ascendingMatters(count: 4, format: .stereo, deviceChannels: 2)
              && !NewTrackInputs.ascendingMatters(count: 4, format: .mono, deviceChannels: 1)
              && NewTrackInputs.ascendingMatters(count: 4, format: .mono, deviceChannels: 2),
              "R NEW TRACK: Ascending is offered only for several mono tracks on a two-input device")
        check(NewTrackFormat.of(.stereo) == .stereo && NewTrackFormat.of(.left) == .mono && NewTrackFormat.of(.right) == .mono,
              "R NEW TRACK: Input 1-2 reads Stereo, Input 1 / Input 2 Mono")

        // Names.
        check(NewTrackNames.numbered("MIDI", from: 5, count: 3) == ["MIDI 5", "MIDI 6", "MIDI 7"], "R NEW TRACK: names number on from the tracks already there")
        check(NewTrackNames.numbered("AUDIO", from: 1, count: 0).isEmpty, "R NEW TRACK: no names for no tracks")
        check(NewTrackType.midi.counted(1) == "1 MIDI TRACK" && NewTrackType.audio.counted(4) == "4 AUDIO TRACKS"
              && NewTrackType.sequencer.counted(2) == "2 STEP SEQUENCERS", "R NEW TRACK: counts read in words")
    }
}

@MainActor extension SelfTest {
    /// The same rules through a Session: one undo step whatever the count, MS26 never missing,
    /// the options pages' choices on every new track.
    static func newTrackRegressions(_ check: (Bool, String) -> Void) {
        NewTrackSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-NEWTRACK-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        s.newProject()
        let before = s.project.tracks.count
        var o = NewTrackOptions()

        // 4 MIDI tracks: MS26 in each, one undo step, all selected, the first focused.
        let four = s.createNewTracks(.midi, count: 4, options: o)
        check(four.count == 4 && s.project.tracks.count == before + 4, "R NEW TRACK: Number of Tracks 4 makes four MIDI tracks")
        let ms26 = PluginSource.internalModule(typeID: MS26Stock.descriptor.typeID)
        check(four.allSatisfy { s.project.track($0)?.instrument?.source == ms26 }, "R NEW TRACK: every new MIDI track starts with MS26")
        check(s.selectedChannelID == four.first && s.selectedTrackIDs == Set(four), "R NEW TRACK: the new tracks are selected, the first focused")
        s.undo()
        check(s.project.tracks.count == before, "R NEW TRACK: one undo takes all four away")

        // 100 audio tracks, mono, Ascending.
        o.format = .mono; o.monoInput = .left; o.ascending = true; o.audioPatch = ""
        let hundred = s.createNewTracks(.audio, count: 100, options: o)
        check(hundred.count == 100 && s.project.tracks.filter { $0.kind == .audio }.count >= 100, "R NEW TRACK: Number of Tracks 100 makes a hundred audio tracks")
        let inputs = hundred.compactMap { s.project.track($0)?.audioInput }
        let expected = NewTrackInputs.plan(count: 100, format: .mono, first: .left, ascending: true, deviceChannels: AudioDevices.inputChannels)
        check(inputs == expected, "R NEW TRACK: each audio track gets its planned input")
        s.undo()
        check(s.project.tracks.count == before, "R NEW TRACK: one undo takes all hundred away")

        // A chosen instrument and MIDI Input reach every track.
        o.instrument = ms26
        o.midiInputDevice = "Keys"
        let two = s.createNewTracks(.midi, count: 2, options: o)
        check(two.allSatisfy { s.project.track($0)?.midiInputDevice == "Keys" }, "R NEW TRACK: MIDI Input reaches every new MIDI track")
        s.undo()

        // Step sequencers: SEQ n numbered on, the window only on the first.
        o.openEditor = true
        let seqs = s.createNewTracks(.sequencer, count: 3, options: o)
        if !DrumKitLibrary.kits.isEmpty {
            check(seqs.count == 3 && seqs.allSatisfy { s.project.track($0)?.sequencer != nil }, "R NEW TRACK: Number of Tracks 3 makes three step sequencers")
            check(Set(seqs.compactMap { s.project.track($0)?.name }).count == 3, "R NEW TRACK: each new step sequencer has its own SEQ number")
            check(s.trackWindows.sequencers.contains(seqs[0]) && !s.trackWindows.sequencers.contains(seqs[2]), "R NEW TRACK: Open Editor opens the first one's window only")
            s.undo()
            check(s.project.tracks.count == before, "R NEW TRACK: one undo takes every new step sequencer and its lanes away")
        }
    }
}
