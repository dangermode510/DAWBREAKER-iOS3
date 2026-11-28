// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Session: Get Started (the one-time guided tour)
//
// The rules and the steps are in Model/GetStarted.swift and Model/GetStartedText.swift; the
// card and the ring are UI/GetStartedViews.swift. This file holds the tour's state, builds the
// plug-in chapters from the catalogs, opens the windows each step asks for (and puts the
// layout back afterwards) and does each step's Try it.

/// The tour's state, watched only by the card, the ring and the views that start it.
final class GetStartedGuide: ObservableObject {
    /// The step showing, nil while the tour is closed (set only by Session, this file).
    @Published fileprivate(set) var index: Int? = nil
    /// Every step, built once from the catalogs the first time the tour opens.
    private(set) lazy var steps: [TourStep] = GetStartedCatalog.steps()
    /// The windows that were open before the tour, put back when it ends.
    fileprivate var restore: TourPanels? = nil

    var current: TourStep? { index.flatMap { steps.indices.contains($0) ? steps[$0] : nil } }
    var isRunning: Bool { index != nil }
    /// The part of the screen ringed right now.
    var spot: TourSpot? { current?.spot }
}

/// The stock plug-ins, read from the catalogs in the order the Library lists them.
enum GetStartedCatalog {
    static func steps() -> [TourStep] {
        GetStartedTour.steps(instruments: instruments, midiFX: midiFX, audioFX: audioFX, rack: rack)
    }

    static var instruments: [TourPlugin] {
        StockCatalog.folders(.instrument).flatMap { f in f.items.compactMap(\.descriptor).map { tour($0, folder: f.title) } }
    }

    /// Stock Audio FX that go in Quick Track's Audio FX (the 500-series panels are in `rack`).
    static var audioFX: [TourPlugin] {
        StockCatalog.folders(.audioEffect, include: { !Rack.isSeries500($0.source) })
            .flatMap { f in f.items.compactMap(\.descriptor).map { tour($0, folder: f.title) } }
    }

    static var midiFX: [TourPlugin] {
        MidiEffectCatalog.all.map {
            TourPlugin(typeID: $0.typeID, name: $0.displayName, subtitle: $0.subtitle, folder: PluginFolders.title($0.category.rawValue))
        }
    }

    /// Every 500-series folder with its modules (Console E and Red Clip included), as the Efx
    /// Rack's browser lists them.
    static var rack: [TourRackFolder] {
        Series500Entry.folders(Series500Entry.all).map { f in
            TourRackFolder(key: f.key, title: f.title, modules: f.items.map {
                TourPlugin(typeID: $0.typeID, name: $0.displayName, subtitle: $0.subtitle, folder: f.title)
            })
        }
    }

    private static func tour(_ d: StockDescriptor, folder: String) -> TourPlugin {
        TourPlugin(typeID: d.typeID, name: d.displayName, subtitle: d.subtitle, folder: folder)
    }
}

extension Session {
    // MARK: Opening, moving and closing

    /// Opens the tour: from the start, or (`resume`) at the step it was on when it last closed.
    func startGetStarted(resume: Bool = false) {
        let g = getStarted
        if g.restore == nil { g.restore = getStartedPanels }
        AppSettings.shared.getStartedSeen = true
        showGetStartedStep(resume ? GetStartedPosition.resume(AppSettings.shared.getStartedStep, in: g.steps) : 0)
    }

    /// The first time a project shows after install, the tour opens by itself.
    func startGetStartedIfNew(projectsPageShowing: Bool) {
        guard !getStarted.isRunning,
              GetStartedPosition.opensByItself(seen: AppSettings.shared.getStartedSeen, projectsPageShowing: projectsPageShowing) else { return }
        startGetStarted()
    }

    func getStartedNext() {
        guard let i = getStarted.index else { return }
        if let n = GetStartedPosition.next(i, count: getStarted.steps.count) { showGetStartedStep(n) }
        else { endGetStarted(finished: true) }
    }

    func getStartedBack() {
        guard let i = getStarted.index else { return }
        showGetStartedStep(GetStartedPosition.back(i))
    }

    func getStartedJump(_ chapter: TourChapter) {
        if let i = GetStartedPosition.start(of: chapter, in: getStarted.steps) { showGetStartedStep(i) }
    }

    /// End (or the last step's Done): the windows go back the way they were. A tour ended part
    /// way remembers its step for Resume; a finished one starts from the top next time.
    func endGetStarted(finished: Bool = false) {
        let g = getStarted
        guard g.isRunning else { return }
        AppSettings.shared.getStartedStep = finished ? "" : (g.current?.id ?? "")
        if let before = g.restore { setGetStartedPanels(before) }
        g.restore = nil
        g.index = nil
    }

    private func showGetStartedStep(_ i: Int) {
        let g = getStarted
        guard g.steps.indices.contains(i) else { return }
        g.index = i
        AppSettings.shared.getStartedStep = g.steps[i].id
        if let panels = g.steps[i].panels { setGetStartedPanels(panels.allowed) }
    }

    // MARK: The windows a step needs

    /// Which windows are open now, in the tour's terms.
    var getStartedPanels: TourPanels {
        var p = TourPanels.closed
        if browserOpen { p.insert(.library) }
        if inspectorOpen { p.insert(.inspector) }
        if faderDockOpen { p.insert(.fader) }
        if editorOpen { p.insert(.editor) }
        if pluginAreaOpen { p.insert(.plugins) }
        if mixerPaneOpen { p.insert(.mixer) }
        if playSurfaceOpen { p.insert(.playSurface) }
        return p
    }

    /// Opens exactly these windows (each flag only set when it changes, so nothing reloads),
    /// and leaves full screen so they can all be seen.
    func setGetStartedPanels(_ p: TourPanels) {
        if maximizedDock != nil { maximizedDock = nil }
        func set(_ flag: ReferenceWritableKeyPath<Session, Bool>, _ panel: TourPanels) {
            let on = p.contains(panel)
            if self[keyPath: flag] != on { self[keyPath: flag] = on }
        }
        set(\.browserOpen, .library)
        set(\.inspectorOpen, .inspector)
        set(\.faderDockOpen, .fader)
        set(\.editorOpen, .editor)
        set(\.pluginAreaOpen, .plugins)
        set(\.mixerPaneOpen, .mixer)
        set(\.playSurfaceOpen, .playSurface)
    }

    // MARK: Try it

    /// A step's Try it: one ordinary, undoable edit, the same ones the + menus and the Library make.
    func getStartedTry(_ t: TourTry) {
        switch t {
        case .plugin(let kind, let typeID):
            getStartedLoad(typeID, kind)
        case .newAudioTrack:
            addTrack(kind: .audio)
            flash("NEW AUDIO TRACK")
        case .newInstrumentTrack:
            addSoftwareInstrumentTrack()
            flash("NEW SOFTWARE INSTRUMENT TRACK · MS26 · SWAP IT ON ITS CARD")
        case .newStepSequencer:
            if createDrumSequencer() != nil { flash("NEW STEP SEQUENCER") }
        case .newAux:
            let bus = addSendBus()
            if !mixerPaneOpen { mixerPaneOpen = true }
            flash("NEW AUX · BUS \(bus + 1)")
        case .openEfxRack:
            installSeries500Rack(selectedChannelID ?? project.tracks.first?.id ?? project.master.id)
        }
    }

    /// Loads a stock plug-in: an instrument on a new track; MIDI FX on the selected MIDI track
    /// (a new one if none is selected); Audio FX and 500-series modules on the selected track
    /// (a new audio track in an empty song). Quick Track or the Efx Rack opens to show it.
    func getStartedLoad(_ typeID: String, _ kind: TourPluginKind) {
        let source = PluginSource.internalModule(typeID: typeID)
        switch kind {
        case .instrument:
            addInstrumentTrack(source)
            pluginTab = 0
            if !pluginAreaOpen { pluginAreaOpen = true }
            flash("\(source.displayName) ON A NEW TRACK")
        case .midiFX:
            if selectedChannelID.flatMap({ project.track($0) })?.kind != .midi { addTrack(kind: .midi) }
            flash(addToSelectedTrack(source, kind: .midiEffect).uppercased())
            if !pluginAreaOpen { pluginAreaOpen = true }
        case .audioFX, .rack500:
            if project.tracks.isEmpty { addTrack(kind: .audio) }
            flash(addToSelectedTrack(source, kind: .audioEffect).uppercased())
            if kind == .rack500, let id = selectedChannelID ?? project.tracks.first?.id { openRack(id) }
            else if !pluginAreaOpen { pluginAreaOpen = true }
        }
    }
}
