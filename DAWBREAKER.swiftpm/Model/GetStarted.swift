// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Get Started: the one-time guided tour (rules)
//
// Shown once, the first time a project opens after install (Settings › General › Get Started
// and the project menu bring it back). A docked card under the workspace walks through the
// screen, the workflows and every stock plug-in, one step at a time; the part of the screen a
// step talks about gets a ring (a drawn outline that takes no touches), and the windows the
// step needs open by themselves. The layout from before the tour comes back when it ends.
//
// Pure: no SwiftUI, no Session, no catalogs. The steps for the plug-ins are built from lists
// the app passes in (Model/Session+GetStarted.swift reads the catalogs), so a new stock
// plug-in joins the tour by itself; its words come from `GetStartedText` (Model/GetStartedText.swift)
// and the self-test fails while one is missing. Linux: tools/getstarted/check.sh.

/// The tour's chapters, in order.
enum TourChapter: String, CaseIterable, Codable {
    case welcome = "Welcome"
    case screen = "The Screen"
    case tracks = "Tracks"
    case recording = "Recording"
    case editors = "Editors"
    case arrange = "Arranging"
    case plugins = "Plug-ins and Library"
    case instruments = "Instruments"
    case midiFX = "MIDI FX"
    case audioFX = "Audio FX"
    case rack = "500-Series Efx Rack"
    case mixer = "Mixer and Routing"
    case automation = "Automation and Modulation"
    case windows = "Windows and Keys"
    case finish = "Projects and Export"
}

/// A part of the screen a step can ring. Views mark themselves with `.tourSpot(_:)`
/// (UI/GetStartedViews.swift); a spot that is not on screen simply draws no ring.
enum TourSpot: String, CaseIterable, Codable {
    // Control bar
    case projects, undo, transport, record, capture, cycle, display, metronome, typing, settings
    // Bottom bar
    case libraryKey, inspectorKey, faderKey, playSurfaceKey, editorsKey, pluginsKey, mixerKey
    // Tracks area
    case functionButtons, addTrack, trackHeaders, ruler, tracksArea
    // Windows
    case libraryPanel, inspectorPanel, faderPanel, editorWindow, pluginsWindow, mixerWindow, playSurfaceWindow
}

/// The windows a step opens. Everything not listed closes while the step shows; nil leaves the
/// screen as it is. The layout from before the tour is put back when it ends.
struct TourPanels: OptionSet, Hashable, Codable {
    let rawValue: Int
    static let library = TourPanels(rawValue: 1 << 0)
    static let inspector = TourPanels(rawValue: 1 << 1)
    static let fader = TourPanels(rawValue: 1 << 2)
    static let editor = TourPanels(rawValue: 1 << 3)
    static let plugins = TourPanels(rawValue: 1 << 4)
    static let mixer = TourPanels(rawValue: 1 << 5)
    static let playSurface = TourPanels(rawValue: 1 << 6)
    /// Every window closed (not `.none`, which an optional `panels` would read as nil).
    static let closed: TourPanels = []

    /// Library and Inspector share one place on the left: asking for both shows the Library.
    var allowed: TourPanels { contains(.library) ? subtracting(.inspector) : self }
}

/// Which list a stock plug-in step comes from.
enum TourPluginKind: String, Codable {
    case instrument, midiFX, audioFX, rack500
}

/// "Try it" on a step: something small and undoable the step lets you do right there.
enum TourTry: Equatable {
    case plugin(TourPluginKind, typeID: String)
    case newAudioTrack, newInstrumentTrack, newStepSequencer, newAux
    case openEfxRack

    /// The key's words.
    var title: String {
        switch self {
        case .plugin(.instrument, _): return "Add a track with it"
        case .plugin(.rack500, _): return "Put it in the Efx Rack"
        case .plugin: return "Add it to the selected track"
        case .newAudioTrack: return "Add an audio track"
        case .newInstrumentTrack: return "Add an instrument track"
        case .newStepSequencer: return "Add a Step Sequencer"
        case .newAux: return "Add an aux"
        case .openEfxRack: return "Open the Efx Rack"
        }
    }
}

/// A stock plug-in as the tour lists it (read from the catalogs by the app).
struct TourPlugin: Equatable {
    let typeID: String
    let name: String
    let subtitle: String
    /// The folder it is listed under in the Library ("Synthesizer", "Dynamics" …).
    let folder: String
}

/// One folder of the 500-series list with its modules.
struct TourRackFolder: Equatable {
    /// The category key (EffectCategory raw value: "AMPS", "EQ" …).
    let key: String
    let title: String
    let modules: [TourPlugin]
}

/// One step of the tour.
struct TourStep: Equatable, Identifiable {
    let id: String
    let chapter: TourChapter
    let title: String
    let text: String
    var spot: TourSpot? = nil
    var panels: TourPanels? = nil
    /// The keyboard shortcut, shown beside the text ("X", "Shift-R").
    var keys: String? = nil
    var tryIt: TourTry? = nil
    /// 500-series folders: every module in it, each one a key that loads it.
    var modules: [TourPlugin] = []
}

// MARK: Building the tour

enum GetStartedTour {
    /// The whole tour: the written chapters with the plug-in chapters built from the catalog lists.
    static func steps(instruments: [TourPlugin], midiFX: [TourPlugin], audioFX: [TourPlugin], rack: [TourRackFolder]) -> [TourStep] {
        var out: [TourStep] = []
        for chapter in TourChapter.allCases {
            out += GetStartedText.written(chapter)
            switch chapter {
            case .instruments: out += instruments.map { pluginStep($0, .instrument, chapter) }
            case .midiFX: out += midiFX.map { pluginStep($0, .midiFX, chapter) }
            case .audioFX: out += audioFX.map { pluginStep($0, .audioFX, chapter) }
            case .rack: out += rack.filter { !$0.modules.isEmpty }.map(rackStep)
            default: break
            }
            out += GetStartedText.closing(chapter)
        }
        return out
    }

    static func pluginStep(_ p: TourPlugin, _ kind: TourPluginKind, _ chapter: TourChapter) -> TourStep {
        let tip = GetStartedText.pluginTips[p.typeID] ?? ""
        let head = "\(p.subtitle). In the \(p.folder) folder."
        return TourStep(id: "\(chapter.rawValue).\(p.typeID)", chapter: chapter, title: p.name,
                        text: tip.isEmpty ? head : head + " " + tip,
                        spot: .pluginsWindow, panels: .plugins, tryIt: .plugin(kind, typeID: p.typeID))
    }

    static func rackStep(_ f: TourRackFolder) -> TourStep {
        let tip = GetStartedText.rackFolderTips[f.key] ?? ""
        let names = f.modules.count == 1 ? "1 module" : "\(f.modules.count) modules"
        return TourStep(id: "rack.\(f.key)", chapter: .rack, title: "\(f.title) · \(names)",
                        text: tip.isEmpty ? "Tap a module to put it in the selected track's Efx Rack." : tip + " Tap a module to put it in the selected track's Efx Rack.",
                        spot: .pluginsWindow, panels: .plugins, modules: f.modules)
    }

    /// What is missing from the words for these plug-ins (the self-test lists them).
    static func missingTips(_ plugins: [TourPlugin]) -> [String] {
        plugins.filter { (GetStartedText.pluginTips[$0.typeID] ?? "").isEmpty }.map(\.name)
    }

    static func missingFolderTips(_ folders: [TourRackFolder]) -> [String] {
        folders.filter { (GetStartedText.rackFolderTips[$0.key] ?? "").isEmpty }.map(\.title)
    }
}

// MARK: Moving through it

enum GetStartedPosition {
    /// The step after `index`, nil past the last one (the tour is finished).
    static func next(_ index: Int, count: Int) -> Int? { index + 1 < count ? index + 1 : nil }

    /// The step before `index`; the first step stays put.
    static func back(_ index: Int) -> Int { max(0, index - 1) }

    /// The first step of a chapter (the chapter menu).
    static func start(of chapter: TourChapter, in steps: [TourStep]) -> Int? { steps.firstIndex { $0.chapter == chapter } }

    /// Where Resume picks up: the saved step if it still exists, else the start.
    static func resume(_ id: String?, in steps: [TourStep]) -> Int {
        guard let id, let i = steps.firstIndex(where: { $0.id == id }) else { return 0 }
        return i
    }

    /// "Step 4 of 12" inside the chapter, for the card.
    static func place(_ index: Int, in steps: [TourStep]) -> (number: Int, of: Int) {
        guard steps.indices.contains(index) else { return (0, 0) }
        let chapter = steps[index].chapter
        let inChapter = steps.indices.filter { steps[$0].chapter == chapter }
        return ((inChapter.firstIndex(of: index) ?? 0) + 1, inChapter.count)
    }

    /// 0…1 through the whole tour, for the card's progress line.
    static func progress(_ index: Int, count: Int) -> Double {
        count > 1 ? Double(min(max(index, 0), count - 1)) / Double(count - 1) : 1
    }

    /// The tour opens itself once: after the first project opens, until it has been seen.
    static func opensByItself(seen: Bool, projectsPageShowing: Bool) -> Bool { !seen && !projectsPageShowing }
}

// MARK: The ring

enum GetStartedRing {
    /// How far the ring stands off a key, and how far inside a window it is drawn.
    static let keyGap: CGFloat = 5
    static let windowInset: CGFloat = 3

    /// Where the ring goes around `target` (both in the workspace's space): just outside a key
    /// or a bar, just inside a window (whose edges may be the screen's), and never past the
    /// workspace's own edges, so it is always whole and never covers a neighbour's controls.
    static func frame(around target: CGRect, in space: CGSize) -> CGRect? {
        guard target.width > 1, target.height > 1, space.width > 1, space.height > 1 else { return nil }
        let isWindow = target.width >= 400 && target.height >= 160
        let ring = isWindow ? target.insetBy(dx: windowInset, dy: windowInset) : target.insetBy(dx: -keyGap, dy: -keyGap)
        let bounds = CGRect(origin: .zero, size: space).insetBy(dx: 2, dy: 2)
        let r = ring.intersection(bounds)
        return r.isNull || r.width < 2 || r.height < 2 ? nil : r
    }
}
