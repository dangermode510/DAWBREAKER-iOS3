// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: Get Started, the guided tour (Model/GetStarted.swift), R GET STARTED
//
// Pure: no Session, no SwiftUI, no catalogs (the plug-in lists here are made up). Also run on
// Linux by tools/getstarted/check.sh. The catalog and session checks (every stock plug-in and
// 500-series folder has its words, Try it, the windows coming back) are in
// `getStartedRegressions` below.

enum GetStartedSelfTest {
    static let sampleInstruments = [TourPlugin(typeID: "t.synth", name: "SYNTH", subtitle: "A synth", folder: "Synthesizer"),
                                    TourPlugin(typeID: "t.drums", name: "DRUMS", subtitle: "A kit", folder: "Drums")]
    static let sampleMidi = [TourPlugin(typeID: "t.arp", name: "ARP", subtitle: "Arpeggiator", folder: "Arpeggiator")]
    static let sampleAudio = [TourPlugin(typeID: "t.eq", name: "EQ", subtitle: "An EQ", folder: "EQ")]
    static let sampleRack = [TourRackFolder(key: "EQ", title: "EQ", modules: [TourPlugin(typeID: "t.m1", name: "M1", subtitle: "One", folder: "EQ"),
                                                                             TourPlugin(typeID: "t.m2", name: "M2", subtitle: "Two", folder: "EQ")]),
                             TourRackFolder(key: "PITCH", title: "Pitch", modules: [])]

    static func run(_ check: (Bool, String) -> Void) {
        let steps = GetStartedTour.steps(instruments: sampleInstruments, midiFX: sampleMidi, audioFX: sampleAudio, rack: sampleRack)

        // The tour's shape.
        check(Set(steps.map(\.id)).count == steps.count, "R GET STARTED: every step has its own id (Resume finds it again)")
        check(TourChapter.allCases.allSatisfy { c in steps.contains { $0.chapter == c } }, "R GET STARTED: every chapter has steps")
        check(steps.map(\.chapter) == steps.map(\.chapter).sorted { TourChapter.allCases.firstIndex(of: $0)! < TourChapter.allCases.firstIndex(of: $1)! },
              "R GET STARTED: the chapters run in order, never interleaved")
        check(steps.allSatisfy { !$0.title.isEmpty && !$0.text.isEmpty }, "R GET STARTED: every step has a title and words")
        check(steps.allSatisfy { $0.text.count <= 560 && $0.title.count <= 48 }, "R GET STARTED: every step's words fit the card")
        check(!steps.contains { $0.text.contains("Tyrone") || $0.title.contains("Tyrone") }, "R GET STARTED: plain feature notes, nobody named")

        // Plug-in chapters come from the lists.
        let synth = steps.first { $0.id == "Instruments.t.synth" }
        check(synth?.tryIt == .plugin(.instrument, typeID: "t.synth") && synth?.panels == .plugins && synth?.spot == .pluginsWindow
              && synth?.text.hasPrefix("A synth. In the Synthesizer folder.") == true,
              "R GET STARTED: each stock instrument gets a step: what it is, its folder, Try it adds a track with it")
        check(steps.contains { $0.tryIt == .plugin(.midiFX, typeID: "t.arp") } && steps.contains { $0.tryIt == .plugin(.audioFX, typeID: "t.eq") },
              "R GET STARTED: each stock MIDI FX and Audio FX gets a step with Try it")
        let eqFolder = steps.first { $0.id == "rack.EQ" }
        check(eqFolder?.modules.map(\.typeID) == ["t.m1", "t.m2"] && eqFolder?.title == "EQ · 2 modules" && !steps.contains { $0.id == "rack.PITCH" },
              "R GET STARTED: each 500-series folder gets a step listing every module in it; empty folders are skipped")
        check(GetStartedTour.missingTips(sampleInstruments) == ["SYNTH", "DRUMS"] && GetStartedTour.missingTips([]) == [],
              "R GET STARTED: a plug-in without its words is reported")
        check(GetStartedTour.missingFolderTips(sampleRack).isEmpty, "R GET STARTED: the sample folders (EQ, Pitch) have their words")
        let order = steps.map(\.id)
        if let intro = order.firstIndex(of: "instruments.intro"), let one = order.firstIndex(of: "Instruments.t.synth"), let more = order.firstIndex(of: "instruments.more") {
            check(intro < one && one < more, "R GET STARTED: a plug-in chapter opens with its intro and ends with its closing step")
        } else {
            check(false, "R GET STARTED: a plug-in chapter opens with its intro and ends with its closing step")
        }

        // Moving through it.
        check(GetStartedPosition.next(0, count: 3) == 1 && GetStartedPosition.next(2, count: 3) == nil, "R GET STARTED: Next steps on; past the last step the tour is done")
        check(GetStartedPosition.back(0) == 0 && GetStartedPosition.back(4) == 3, "R GET STARTED: Back stops at the first step")
        check(GetStartedPosition.start(of: .mixer, in: steps).map { steps[$0].id } == "mixer.open", "R GET STARTED: the chapter menu jumps to a chapter's first step")
        check(GetStartedPosition.resume("mixer.sends", in: steps) == steps.firstIndex { $0.id == "mixer.sends" }
              && GetStartedPosition.resume("gone", in: steps) == 0 && GetStartedPosition.resume(nil, in: steps) == 0,
              "R GET STARTED: Resume picks up at the saved step, or the start if it no longer exists")
        if let i = steps.firstIndex(where: { $0.id == "Instruments.t.drums" }) {
            let p = GetStartedPosition.place(i, in: steps)
            check(p.number == 3 && p.of == 4, "R GET STARTED: the card counts the step inside its chapter (intro, 2 instruments, closing)")
        } else {
            check(false, "R GET STARTED: the card counts the step inside its chapter")
        }
        check(GetStartedPosition.progress(0, count: 5) == 0 && GetStartedPosition.progress(4, count: 5) == 1 && GetStartedPosition.progress(9, count: 5) == 1,
              "R GET STARTED: progress runs 0 to 1 over the tour")
        check(GetStartedPosition.opensByItself(seen: false, projectsPageShowing: false) && !GetStartedPosition.opensByItself(seen: true, projectsPageShowing: false)
              && !GetStartedPosition.opensByItself(seen: false, projectsPageShowing: true),
              "R GET STARTED: it opens by itself once, after the Projects page closes")

        // The windows a step asks for.
        check(TourPanels([.library, .inspector, .mixer]).allowed == [.library, .mixer] && TourPanels([.inspector]).allowed == [.inspector],
              "R GET STARTED: Library and Inspector share one place; asking for both shows the Library")
        check(steps.allSatisfy { $0.panels.map { $0.allowed == $0 } ?? true }, "R GET STARTED: no step asks for the Library and the Inspector at once")
        check(steps.first { $0.id == "editors.open" }?.panels == .editor && steps.first { $0.id == "mixer.open" }?.panels == .mixer,
              "R GET STARTED: the Editors and Mixer steps open their windows")
        check(steps.first { $0.id == "tracks.add" }?.panels == .closed && steps.first { $0.id == "tracks.headers" }?.panels == .closed,
              "R GET STARTED: the Tracks steps close every window so the tracks show (an empty set, not nil)")

        // The ring.
        let space = CGSize(width: 1000, height: 700)
        check(GetStartedRing.frame(around: CGRect(x: 100, y: 10, width: 40, height: 40), in: space) == CGRect(x: 95, y: 5, width: 50, height: 50),
              "R GET STARTED: the ring stands just outside a key")
        check(GetStartedRing.frame(around: CGRect(x: 0, y: 300, width: 1000, height: 400), in: space) == CGRect(x: 3, y: 303, width: 994, height: 394),
              "R GET STARTED: the ring sits just inside a window, so it is whole at the screen's edges")
        check(GetStartedRing.frame(around: CGRect(x: 0, y: 0, width: 40, height: 40), in: space) == CGRect(x: 2, y: 2, width: 43, height: 43),
              "R GET STARTED: the ring never runs off the workspace")
        check(GetStartedRing.frame(around: CGRect(x: 2000, y: 0, width: 40, height: 40), in: space) == nil
              && GetStartedRing.frame(around: .zero, in: space) == nil,
              "R GET STARTED: a spot that is off screen or not laid out draws no ring")
    }
}

#if canImport(UIKit)
@MainActor extension SelfTest {
    static func getStartedRegressions(_ check: (Bool, String) -> Void) {
        GetStartedSelfTest.run(check)

        // Every stock plug-in and 500-series folder has its words; every module is listed.
        let instruments = GetStartedCatalog.instruments, midi = GetStartedCatalog.midiFX, audio = GetStartedCatalog.audioFX
        let rack = GetStartedCatalog.rack
        let missing = GetStartedTour.missingTips(instruments + midi + audio) + GetStartedTour.missingFolderTips(rack)
        check(missing.isEmpty, "R GET STARTED: every stock plug-in and 500-series folder has its words in Model/GetStartedText.swift (missing: \(missing.joined(separator: ", ")))")
        check(instruments.count == StockCatalog.stock(of: .instrument).count && midi.count == MidiEffectCatalog.all.count,
              "R GET STARTED: every stock instrument and MIDI FX has a step")
        let listed = Set(rack.flatMap { $0.modules.map(\.typeID) })
        check(EffectCatalog.all.allSatisfy { listed.contains($0.typeID) } && Rack.series500StockTypeIDs.isSubset(of: listed)
              && audio.allSatisfy { !listed.contains($0.typeID) } && !audio.isEmpty,
              "R GET STARTED: every 500-series module (Red Clip too) is in a rack step; the other stock Audio FX have their own steps")

        // Through a real session: the windows open per step and come back afterwards; Try it is one undo step.
        let app = AppSettings.shared
        let savedSeen = app.getStartedSeen, savedStep = app.getStartedStep
        defer { app.getStartedSeen = savedSeen; app.getStartedStep = savedStep }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-GS-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        s.newProject()
        s.setGetStartedPanels([.inspector, .fader])
        app.getStartedSeen = false
        s.startGetStartedIfNew(projectsPageShowing: true)
        check(!s.getStarted.isRunning, "R GET STARTED: the tour waits while the Projects page is up")
        s.startGetStartedIfNew(projectsPageShowing: false)
        check(s.getStarted.index == 0 && app.getStartedSeen && s.getStartedPanels == .closed,
              "R GET STARTED: it opens by itself the first time, on its first step, with the screen cleared")
        s.endGetStarted()
        s.startGetStartedIfNew(projectsPageShowing: false)
        check(!s.getStarted.isRunning, "R GET STARTED: once seen, it never opens by itself again")
        s.startGetStarted()
        s.getStartedJump(.mixer)
        check(s.getStarted.current?.id == "mixer.open" && s.mixerPaneOpen && !s.editorOpen && app.getStartedStep == "mixer.open",
              "R GET STARTED: the Mixer chapter opens the Mixer and remembers the step")
        s.getStartedNext()
        check(s.getStarted.current?.id == "mixer.sends", "R GET STARTED: Next goes to the next step")
        s.getStartedBack()
        check(s.getStarted.current?.id == "mixer.open", "R GET STARTED: Back goes to the step before")
        s.endGetStarted()
        check(!s.getStarted.isRunning && s.getStartedPanels == [.inspector, .fader] && app.getStartedStep == "mixer.open",
              "R GET STARTED: End puts the windows back the way they were and keeps the step for Resume")
        s.startGetStarted(resume: true)
        check(s.getStarted.current?.id == "mixer.open", "R GET STARTED: Resume picks up at that step")
        if let last = s.getStarted.steps.indices.last {
            s.getStartedJump(.finish)
            while let i = s.getStarted.index, i < last { s.getStartedNext() }
            s.getStartedNext()
        }
        check(!s.getStarted.isRunning && app.getStartedStep.isEmpty && s.getStartedPanels == [.inspector, .fader],
              "R GET STARTED: Done on the last step closes it; next time it starts from the top")

        let before = s.project.tracks.count
        if let first = instruments.first { s.getStartedTry(.plugin(.instrument, typeID: first.typeID)) }
        check(s.project.tracks.count == before + 1 && s.project.tracks.last?.instrument?.source.internalTypeID == instruments.first?.typeID,
              "R GET STARTED: Try it on an instrument adds a track playing it")
        s.undo()
        check(s.project.tracks.count == before, "R GET STARTED: Try it is one undo step")
        s.getStartedTry(.newAudioTrack)
        let track = s.project.tracks.last?.id
        if let fx = audio.first { s.getStartedLoad(fx.typeID, .audioFX) }
        if let module = rack.first?.modules.first { s.getStartedLoad(module.typeID, .rack500) }
        let t = track.flatMap { s.project.track($0) }
        let insertedModule = t?.rack.quickLoaded
            .first(where: { $0.source.internalTypeID == Series500Stock.typeID })
            .map { Series500InsertState.decoded($0.auState) }
        check(t?.rack.slots.compactMap { $0?.source.internalTypeID }.contains(audio.first?.typeID ?? "") == true
              && insertedModule?.bays.contains { $0?.source.internalTypeID == rack.first?.modules.first?.typeID } == true,
              "R GET STARTED: Try it puts Audio FX and a 500-series module in the selected track's insert")
        if let arp = midi.first { s.getStartedLoad(arp.typeID, .midiFX) }
        check(s.selectedChannelID.flatMap { s.project.track($0) }.map { $0.kind == .midi && !$0.midiRack.loaded.isEmpty } == true,
              "R GET STARTED: Try it on a MIDI FX with an audio track selected adds a MIDI track and puts it there")
    }
}
#endif
