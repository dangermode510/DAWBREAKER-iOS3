// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - Built-in stock plug-ins
//
// Danger Audio's own apps compiled into DAWBREAKER: Red Clip, MS26 and the optional Console E channel-strip insert,
// plus the stock PRISM EQ, DOWNSHIFT and Q-Sampler written for the DAW itself.
// Each keeps its own code under Stock/<Name>/ (ported by tools/port_app.py, which renames the
// few top-level names that collide) and its own parameter map, presets and faceplate. The DAW
// sees each one through `StockPlugin`: a factory for the DSP, the face to show in the
// plug-in window, and a state blob to save with the project.
//
// The DSP objects are the same ones the apps and their AUv3s run; nothing is re-implemented.

/// A stock plug-in instance: the DSP processor plus the objects its face needs.
protocol StockInstance: AnyObject {
    /// Audio effects: the rack processor. nil for instruments (which render MIDI instead).
    var audioProcessor: AudioProcessor? { get }
    /// Instruments: the synth renderer. nil for effects.
    var instrument: StockInstrument? { get }
    /// Saved with the project, restored on load (the app's own preset format).
    func stateData() -> Data?
    func restore(_ data: Data)
    /// The plug-in's own face, shown in the plug-in window.
    @MainActor func makeFace() -> AnyView
    /// Main thread. Each control moved on the face: its name and value text, for the
    /// control bar's readout (set by the engine when the instance is made).
    var parameterReadout: ((String, String) -> Void)? { get set }
}

/// A stock plug-in that edits its track's recordings as notes on its own face (PITCHLINE): the
/// engine tells it its slot's instance when the instance is made, so the face can find the track.
protocol StockNotesPage: AnyObject {
    var notesInstanceID: UUID? { get set }
}

/// Stock faces report every value they write, including whole-patch loads (preset, undo,
/// restore) that touch every control at once. This passes on a change only when one control
/// (or a linked pair, e.g. Red Clip's LINK) moved in the same run-loop turn, so a preset
/// load never shows a random last parameter.
final class StockReadoutCoalescer {
    private var pending: [(String, String)] = []
    private var scheduled = false
    var output: ((String, String) -> Void)?

    func report(_ name: String, _ value: String) {
        pending.append((name, value))
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let changes = self.pending
            self.pending.removeAll()
            self.scheduled = false
            if let first = changes.first, changes.count <= 2 { self.output?(first.0, first.1) }
        }
    }

    /// A number with only the decimals it needs, plus its unit.
    static func number(_ v: Double, _ unit: String) -> String {
        let a = abs(v)
        let text = a >= 100 ? String(format: "%.0f", v) : a >= 10 ? String(format: "%.1f", v) : String(format: "%.2f", v)
        return unit.isEmpty ? text : "\(text) \(unit)"
    }
}

/// A built-in instrument as the engine drives it: MIDI in with sample offsets, audio out.
protocol StockInstrument: AnyObject {
    /// Main thread, before the first render and after a sample-rate change.
    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox)
    /// Audio thread. Writes `frames` of stereo into the block.
    func render(_ block: StereoBlock, midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int)
    /// Audio thread. Every voice off (track removed, transport panic).
    func allNotesOff()
    /// Audio thread, before render: the instrument plays notes of its own (BreaKing's LOOP mode).
    /// Then those notes are the track's take, and the keys that start and stop them are not.
    var playsOwnNotes: Bool { get }
    /// Audio thread, right after render: the notes it played by itself in that block
    /// (frame, status 0x90 / 0x80, pitch, velocity).
    func forEachOwnNote(_ visit: (Int, UInt8, UInt8, UInt8) -> Void)
    /// Main thread: how many samples late its sound comes out (look-ahead, oversampling), for
    /// plug-in delay compensation. Fixed for a sample rate.
    var latencySamples: Int { get }
}

extension StockInstrument {
    var playsOwnNotes: Bool { false }
    var latencySamples: Int { 0 }
    func forEachOwnNote(_ visit: (Int, UInt8, UInt8, UInt8) -> Void) {}
}

/// A built-in instrument whose knobs automation lanes can drive. The audio thread calls it
/// from the automation plan, before the instrument renders the block.
protocol StockAutomatedInstrument: AnyObject {
    func setAutomatedValue(_ id: String, _ value: Double)
}

extension InstrumentSlot {
    var stockDescriptor: StockDescriptor? { source.internalTypeID.flatMap { StockCatalog.descriptor(for: $0) } }

    /// Everything an automation lane can drive on this instrument (stock instruments only).
    var automatableParameters: [ParameterSpec] { stockDescriptor?.automation?.specs(auState) ?? [] }

    func automationSpec(_ id: ParameterID) -> ParameterSpec? { stockDescriptor?.automation?.spec(id) }

    /// The instrument's own value of a parameter (before automation).
    func baseValue(_ id: ParameterID) -> Double? {
        guard let a = stockDescriptor?.automation else { return nil }
        return a.value(id, auState) ?? a.spec(id)?.defaultValue
    }
}

/// The DAW's clock as a built-in instrument, a synced module or a hosted AUv3 reads it while it
/// renders (written by the engine just before each render; whole-word fields, no lock).
/// One set of values per rendering thread (`Lane`): the audio thread and the render workers
/// share lane 0 (the block being played); each render-ahead worker has its own lane holding the
/// time of the chunk it renders (Engine/RenderAhead.swift), so a synced plug-in rendered ahead
/// sees exactly the time it will be heard at.
final class HostClockBox {
    struct Values {
        var tempo: Double = 120
        var beat: Double = 0           // quarter notes from song start at the block's first frame
        var playing = false
        var recording = false
        var cycling = false
        var cycleStartBeat: Double = 0
        var cycleEndBeat: Double = 0
        var beatsPerBar: Double = 4
        var sampleRate: Double = 48000
        /// Bumped on play / stop / locate (`run`) and on every cycle wrap (`lap`): a hosted AUv3 is
        /// told the transport changed on its first look after either moves.
        var run: UInt32 = 0
        var lap: UInt32 = 0
    }

    static let laneCount = 8
    private let lanes: UnsafeMutablePointer<Values>

    init() {
        lanes = .allocate(capacity: HostClockBox.laneCount)
        lanes.initialize(repeating: Values(), count: HostClockBox.laneCount)
        _ = Lane.current            // the thread-local key is made here, never on the audio thread
    }

    deinit {
        lanes.deinitialize(count: HostClockBox.laneCount)
        lanes.deallocate()
    }

    @inline(__always) private var here: UnsafeMutablePointer<Values> { lanes + Lane.current }

    var tempo: Double { get { here.pointee.tempo } set { here.pointee.tempo = newValue } }
    var beat: Double { get { here.pointee.beat } set { here.pointee.beat = newValue } }
    var playing: Bool { get { here.pointee.playing } set { here.pointee.playing = newValue } }
    var recording: Bool { get { here.pointee.recording } set { here.pointee.recording = newValue } }
    var cycling: Bool { get { here.pointee.cycling } set { here.pointee.cycling = newValue } }
    var cycleStartBeat: Double { get { here.pointee.cycleStartBeat } set { here.pointee.cycleStartBeat = newValue } }
    var cycleEndBeat: Double { get { here.pointee.cycleEndBeat } set { here.pointee.cycleEndBeat = newValue } }
    var beatsPerBar: Double { get { here.pointee.beatsPerBar } set { here.pointee.beatsPerBar = newValue } }
    var sampleRate: Double { get { here.pointee.sampleRate } set { here.pointee.sampleRate = newValue } }
    var run: UInt32 { get { here.pointee.run } set { here.pointee.run = newValue } }
    var lap: UInt32 { get { here.pointee.lap } set { here.pointee.lap = newValue } }

    /// A render-ahead worker, before each chunk: its lane's values.
    @inline(__always) func set(_ v: Values, lane: Int) { lanes[lane % HostClockBox.laneCount] = v }

    /// Which lane the calling thread reads and writes (0 unless it adopted another).
    enum Lane {
        private static let key: pthread_key_t = {
            var k = pthread_key_t()
            pthread_key_create(&k, nil)
            return k
        }()
        @inline(__always) static var current: Int {
            Int(bitPattern: pthread_getspecific(key)) % HostClockBox.laneCount
        }
        /// A render-ahead worker, once when it starts.
        static func adopt(_ lane: Int) {
            pthread_setspecific(key, UnsafeRawPointer(bitPattern: lane % HostClockBox.laneCount))
        }
    }
}

struct StockDescriptor {
    let typeID: String
    let displayName: String
    let subtitle: String
    let kind: PluginKind
    /// Audio effects only (instruments carry no rack category).
    let category: EffectCategory?
    let searchTags: [String]
    /// Makes a fresh, independent instance (DSP + face model). Main thread.
    let make: () -> StockInstance
    /// Parameters the track's automation lanes can drive (nil = none).
    var automation: StockAutomation? = nil
    /// Instruments only: the folder it is listed under (Synthesizer, Sampler, Drums …).
    var instrumentCategory: InstrumentCategory? = nil
    /// Instruments with extra outputs: the aux each one plays into, from the saved
    /// state (aux IDs as text, "" = not routed). The engine adds output i into that aux.
    var auxOutputs: ((Data?) -> [String])? = nil
    /// A face that is a hardware faceplate: its window takes the plate's shape (WindowPlate).
    var plate: WindowPlate? = nil

    /// The category folder every plug-in list puts it in (Model/PluginFolders.swift):
    /// "SYNTHESIZER" … for instruments, "EQ", "DYNAMICS" … for Audio FX.
    var folderKey: String {
        if kind == .instrument { return (instrumentCategory ?? .synthesizer).rawValue }
        return (category ?? .utility).rawValue
    }

    /// "Dynamics", "Synthesizer".
    var folderTitle: String { PluginFolders.title(folderKey) }
}

/// A stock plug-in's automatable parameters. The list can depend on the plug-in's saved state
/// (PRISM EQ offers only the bands in use).
struct StockAutomation {
    /// The parameters to offer, given the slot's state.
    let specs: (Data?) -> [ParameterSpec]
    /// Any of its parameters by ID (range, label, formatting).
    let spec: (ParameterID) -> ParameterSpec?
    /// The value the state itself holds (an empty lane's flat line).
    let value: (ParameterID, Data?) -> Double?
}

/// Main thread. A stock plug-in whose state lives in the project (slot `auState`) on every
/// edit, so undo / redo cover its face, and whose parameters automation lanes can drive.
protocol StockProjectState: AnyObject {
    /// Set by the engine: each edit's new state. `phase` groups a drag into one undo step;
    /// `changes` are the automatable parameters that moved (for latch writing).
    var stateEdited: ((Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)? { get set }
    /// The project's copy of the state changed (undo, redo, paste): show and play it.
    func projectStateChanged(_ data: Data?)
    /// The parameters that have automation lanes on the slot's track right now.
    func automatedParameters(_ ids: Set<ParameterID>)
}

enum StockEditPhase {
    case began, changed, ended, discrete
}

extension RackSlot {
    /// Everything an automation lane can drive on this slot.
    var automatableParameters: [ParameterSpec] {
        if let d = descriptor { return d.parameters }
        return stockDescriptor?.automation?.specs(auState) ?? []
    }

    /// One automatable parameter's spec, built-in modules and stock plug-ins alike.
    func automationSpec(_ id: ParameterID) -> ParameterSpec? {
        descriptor?.spec(id) ?? stockDescriptor?.automation?.spec(id)
    }

    /// The slot's own value of a parameter (before automation).
    func baseValue(_ id: ParameterID) -> Double? {
        if let v = parameters[id] { return v }
        if let s = descriptor?.spec(id) { return s.defaultValue }
        if let a = stockDescriptor?.automation { return a.value(id, auState) ?? a.spec(id)?.defaultValue }
        return nil
    }
}

enum StockCatalog {
    static let all: [StockDescriptor] = [
        Series500Stock.descriptor,
        RedClipStock.descriptor,
        PrismEQStock.descriptor,
        DownshiftStock.descriptor,
        MS26Stock.descriptor,
        BreaKingStock.descriptor,
        QuickSamplerStock.descriptor,
        BassTunerStock.descriptor
    ] + KitEffects.all.map(\.descriptor) + KitInstruments.all.map(\.descriptor)

    static func descriptor(for typeID: String) -> StockDescriptor? { all.first { $0.typeID == typeID } }
    static func stock(of kind: PluginKind) -> [StockDescriptor] { all.filter { $0.kind == kind } }

    /// The folder order for a kind: instrument categories, or effect categories.
    static func folderOrder(_ kind: PluginKind) -> [String] {
        kind == .instrument ? InstrumentCategory.allCases.map(\.rawValue) : EffectCategory.allCases.map(\.rawValue)
    }

    /// Danger Audio plug-ins of one kind by category folder, A to Z inside each
    /// (Model/PluginFolders.swift): the built-in ones, plus the Danger Audio apps installed as
    /// AUv3s that `registry` found (none without one). `include` narrows the list (Audio FX vs
    /// 500-series, search).
    static func folders(_ kind: PluginKind, registry: PluginRegistry? = nil,
                        include: (StockEntry) -> Bool = { _ in true }) -> [PluginFolder<StockEntry>] {
        PluginFolders.group(entries(kind, registry: registry).filter(include), order: folderOrder(kind), folder: \.folderKey, name: \.displayName)
    }

    /// Danger Audio's other apps still hosted as AUv3s: not compiled in and without a category
    /// (DangerAudioApp), so they sit in their own "Danger Audio AUv3" folder.
    static func otherApps(_ kind: PluginKind, registry: PluginRegistry) -> [InstalledPlugin] {
        let builtInNames = Set(all.map { $0.displayName.lowercased() })
        return registry.stock(for: kind).filter {
            !builtInNames.contains($0.component.name.lowercased()) && DangerAudioApp.of(fourCharCodes: $0.component.fourCharCodes) == nil
        }
    }

    /// The built-in plug-ins of one kind, then the Danger Audio apps' AUv3s `registry` found.
    static func entries(_ kind: PluginKind, registry: PluginRegistry? = nil) -> [StockEntry] {
        stock(of: kind).map(StockEntry.builtIn) + (registry?.stock(for: kind) ?? []).compactMap { p in
            DangerAudioApp.of(fourCharCodes: p.component.fourCharCodes).map { StockEntry.app(p.component, $0) }
        }
    }
}

/// One Danger Audio plug-in as the pickers list it: built in, or a Danger Audio app still hosted
/// as an AUv3 (DangerAudioApp). Both carry a category folder, so lists treat them alike.
enum StockEntry {
    case builtIn(StockDescriptor)
    case app(AUv3Component, DangerAudioApp)

    var source: PluginSource {
        switch self {
        case .builtIn(let d): return .internalModule(typeID: d.typeID)
        case .app(let c, _): return .auv3(c)
        }
    }

    /// The built-in plug-in's descriptor (nil for an app's AUv3).
    var descriptor: StockDescriptor? {
        if case .builtIn(let d) = self { return d }
        return nil
    }

    var id: String {
        switch self {
        case .builtIn(let d): return d.typeID
        case .app(let c, _): return c.fourCharCodes
        }
    }

    var displayName: String {
        switch self {
        case .builtIn(let d): return d.displayName
        case .app(let c, _): return c.name
        }
    }

    var subtitle: String {
        switch self {
        case .builtIn(let d): return d.subtitle
        case .app(_, let a): return a.subtitle
        }
    }

    var searchTags: [String] {
        switch self {
        case .builtIn(let d): return d.searchTags
        case .app(_, let a): return a.searchTags
        }
    }

    /// Instruments only: the folder it is listed under.
    var instrumentCategory: InstrumentCategory? {
        switch self {
        case .builtIn(let d): return d.instrumentCategory
        case .app(_, let a): return a.instrumentCategory
        }
    }

    /// Audio FX only: the built-in plug-in's rack category.
    var category: EffectCategory? { descriptor?.category }

    var folderKey: String {
        switch self {
        case .builtIn(let d): return d.folderKey
        case .app(_, let a): return a.instrumentCategory.rawValue
        }
    }

    var folderTitle: String { PluginFolders.title(folderKey) }
}

/// The Efx Rack's list: every 500-series module plus the stock panel with a 500-series face
/// (Red Clip), as one list for the category folders.
struct Series500Entry {
    let typeID: String
    let displayName: String
    let subtitle: String
    let category: EffectCategory
    let searchTags: [String]

    static var all: [Series500Entry] {
        EffectCatalog.all.map { Series500Entry(typeID: $0.typeID, displayName: $0.displayName, subtitle: $0.subtitle, category: $0.category, searchTags: $0.searchTags) }
        + StockCatalog.all.filter { Rack.series500StockTypeIDs.contains($0.typeID) }.map {
            Series500Entry(typeID: $0.typeID, displayName: $0.displayName, subtitle: $0.subtitle, category: $0.category ?? .utility, searchTags: $0.searchTags)
        }
    }

    /// By category folder, A to Z inside each. A module with a second folder
    /// (`EffectCatalog.alsoIn`: EQ COMP under DYNAMICS too) is listed in both.
    static func folders(_ entries: [Series500Entry]) -> [PluginFolder<Series500Entry>] {
        let seconds = entries.flatMap { e in
            (EffectCatalog.alsoIn[e.typeID] ?? []).map { Series500Entry(typeID: e.typeID, displayName: e.displayName, subtitle: e.subtitle, category: $0, searchTags: e.searchTags) }
        }
        return PluginFolders.group(entries + seconds, order: EffectCategory.allCases.map(\.rawValue), folder: { $0.category.rawValue }, name: \.displayName)
    }

    /// The folders of a 500 RACK unit's header menu (RackModuleMenu, Model/PluginFolders.swift):
    /// DANGER AUDIO (the original DAWBREAKER modules and the Red Clip panel), then
    /// every module by category. Built once: the catalog never changes while the app runs.
    static let menuFolders: [PluginFolder<Series500Entry>] = {
        let own = Set(EffectCatalog.original.map(\.typeID)).union(Rack.series500StockTypeIDs)
        return RackModuleMenu.folders(all,
                                      categories: { e in [e.category.rawValue] + (EffectCatalog.alsoIn[e.typeID] ?? []).map(\.rawValue) },
                                      isOwn: { own.contains($0.typeID) },
                                      name: \.displayName)
    }()
}

/// Tall stock panels (Red Clip) drawn larger than "fits the height": `zoom` × the
/// fitted size, but never wider than the space; whatever is taller scrolls.
enum PanelZoom {
    static func scale(panel: CGSize, in space: CGSize, zoom: CGFloat) -> CGFloat {
        guard panel.width > 0, panel.height > 0, space.width > 0, space.height > 0 else { return 1 }
        let fit = min(space.width / panel.width, space.height / panel.height)
        return min(fit * zoom, space.width / panel.width)
    }
}
