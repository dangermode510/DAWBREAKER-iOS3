// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation
import SwiftUI

// MARK: - The stock plug-in kit
//
// The DAW's own instruments and effects written after Q-Sampler and DOWNSHIFT (SPECTRA,
// VOLT, VECTOR, MORPHEIND, CHAMBER, HORNLINE; TRUEPHASE EQ,
// MIRROR EQ, QUADPRESS, HALO, TAPGRID, OFFSET, MANGLE, FINISHER, PITCHLINE, DEFUSE, TIMEBOMB, LUFS METER, SCANNER, BUNKER,
// BLAST RADIUS, SHRAPNEL, DETONATOR) share one plumbing:
//
//   KitDefinition   name, parameter list (the one parameter map for the face, automation,
//                   undo and saving), face layout, and a factory for the DSP.
//   KitMailbox      main → audio: the values (tryLock, never waits), automation masks and any
//                   prepared object (FIR kernel, decoded sample); audio → main: automated
//                   values and the sound for the face's spectrum.
//   KitInstance     the StockInstance: model (values + extras), undo / save / restore,
//                   automation, and `onChange` hooks that rebuild objects on the main thread.
//   KitFace         the soft (neumorphic) face every kit plug-in draws (UI/KitFace.swift).
//
// Each plug-in file only defines its parameters, its DSP and (optionally) a display.

// MARK: Face layout

enum KitControl {
    /// A virtual knob.
    case knob(String)
    /// A larger virtual knob (the main control of a section).
    case big(String)
    /// A row of soft keys, one per step name.
    case keys(String)
    /// A virtual knob that clicks through step names (long lists).
    case stepKnob(String)
    /// One soft key that toggles.
    case toggle(String)
}

struct KitSection {
    let title: String
    let controls: [KitControl]
    init(_ title: String, _ controls: [KitControl]) { self.title = title; self.controls = controls }
}

/// A plug-in's own picture above its controls (curve, taps, pad, sample).
struct KitDisplay {
    let height: CGFloat
    let make: @MainActor (KitInstance) -> AnyView
}

// MARK: Definition

final class KitDefinition {
    let typeID: String
    let name: String
    let subtitle: String
    let kind: PluginKind
    let category: EffectCategory?
    /// Instruments: the folder the plug-in is listed under (Model/PluginFolders.swift).
    var instrumentCategory: InstrumentCategory?
    let tags: [String]
    let params: [KitParam]
    let sections: [KitSection]
    let makeEffect: (() -> KitEffectDSP)?
    let makeSynth: (() -> KitSynthDSP)?
    var display: KitDisplay?
    /// Main thread, after any edit, restore or automation move: rebuild what the DSP needs
    /// from the values and extras (kernels, decoded samples) and hand it over.
    var onChange: ((KitInstance) -> Void)?
    /// The face takes an audio file (import key, Library drop): MORPHEIND.
    var takesAudio = false
    /// Main thread: a file was copied into the app's Audio folder (`fileName`) for this instance.
    var onImport: ((KitInstance, _ fileName: String, _ name: String) -> Void)?
    /// Instruments: a soft keyboard under the display to play the sound from the face.
    var keyboard = false
    /// Effects: the processor keeps its output's L, R pairs for the face's stereo field.
    var stereoField = false
    /// The face's accent: each plug-in's own colour.
    var accent: Color = Hardware.amber
    /// The plug-in's own face (UI/InstrumentFaces*.swift); nil draws the shared KitFace.
    var face: (@MainActor (KitInstance) -> AnyView)?
    /// The face is a hardware faceplate: the window opens at its size and keeps its shape
    /// (Model/PluginWindowLayout.swift › WindowPlate); the face then fills the window exactly.
    var plate: WindowPlate?
    /// Instruments with extra outputs (KitAuxOutputs): the aux each one plays into, from the extras.
    var auxRoutes: ((KitExtras) -> [String])?
    /// Fills in values a state saved by an older version lacks (new knobs that took over part
    /// of an old one's job), before missing ones fall back to their defaults.
    var migrate: ((inout [String: Double]) -> Void)?
    let index: KitIndex

    init(typeID: String, name: String, subtitle: String, kind: PluginKind, category: EffectCategory?, tags: [String],
         params: [KitParam], sections: [KitSection],
         effect: (() -> KitEffectDSP)? = nil, synth: (() -> KitSynthDSP)? = nil) {
        self.typeID = typeID
        self.name = name
        self.subtitle = subtitle
        self.kind = kind
        self.category = category
        self.tags = tags
        self.params = params
        self.sections = sections
        makeEffect = effect
        makeSynth = synth
        index = KitIndex(params)
    }

    var count: Int { params.count }

    /// A parameter's index (traps on a typo: every plug-in's self-test loads every index).
    func i(_ id: String) -> Int { index[id] }
    func lookup(_ id: String) -> Int? { index.lookup(id) }
    func spec(_ id: String) -> ParameterSpec? { index.lookup(id).map { params[$0].spec } }
    var defaults: [Double] { params.map(\.spec.defaultValue) }

    /// The values a saved state holds, missing ones at their default, every one in range.
    func values(from state: KitState?) -> [Double] {
        var saved = state?.values ?? [:]
        migrate?(&saved)
        return index.values(from: saved)
    }

    func state(values: [Double], extras: KitExtras) -> KitState {
        var v: [String: Double] = [:]
        for (i, p) in params.enumerated() { v[p.spec.id.rawValue] = values[i] }
        return KitState(values: v, extras: extras)
    }

    var descriptor: StockDescriptor {
        var d = StockDescriptor(
            typeID: typeID, displayName: name, subtitle: subtitle, kind: kind, category: category, searchTags: tags,
            make: { [unowned self] in KitInstance(self) },
            automation: StockAutomation(
                specs: { [unowned self] _ in self.params.filter(\.automatable).map(\.spec) },
                spec: { [unowned self] id in self.spec(id.rawValue) },
                value: { [unowned self] id, data in
                    guard let i = self.lookup(id.rawValue) else { return nil }
                    return self.values(from: KitState.decoded(data))[i]
                }
            ),
            instrumentCategory: instrumentCategory
        )
        // An approved face (Resources/PluginFaces) is drawn on its fixed 5 : 3 canvas.
        d.plate = PluginFaceDesigns.has(self) ? PluginFaceDesigns.plate : plate
        if let routes = auxRoutes { d.auxOutputs = { routes(KitState.decoded($0)?.extras ?? KitExtras()) } }
        return d
    }
}

// MARK: Model (main thread)

final class KitModel: ObservableObject {
    let definition: KitDefinition
    @Published private(set) var values: [Double]
    @Published private(set) var extras = KitExtras()
    /// A short message on the face (loading, learned, missing file).
    @Published var status: String? = nil
    /// The last designed FIR's error against its curve (`KitKernel.deviation`), for faces that
    /// draw the curve the audio really gets (TRUEPHASE EQ). Not saved.
    @Published var designDeviation: [Double] = []
    var changed: (() -> Void)?
    var onEdit: ((StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    var report: ((String, String) -> Void)?
    private(set) var inGesture = false
    private var gestureLabel: String

    init(_ d: KitDefinition) {
        definition = d
        values = d.defaults
        gestureLabel = d.name
    }

    func value(_ id: String) -> Double { values[definition.i(id)] }

    /// One control moves.
    func set(_ id: String, _ value: Double) {
        let i = definition.i(id)
        let spec = definition.params[i].spec
        let v = spec.clamped(value)
        guard v != values[i] else { return }
        values[i] = v
        changed?()
        let label = "\(definition.name.capitalized) \(spec.label.lowercased())"
        if inGesture { gestureLabel = label }
        onEdit?(inGesture ? .changed : .discrete, label, definition.params[i].automatable ? [(spec.id, v)] : [])
        report?(spec.label, spec.formatted(v))
    }

    /// Several controls at once (presets, learned curves): one undo step.
    func setMany(_ label: String, _ body: (inout [Double], inout KitExtras) -> Void) {
        var v = values, x = extras
        body(&v, &x)
        for i in v.indices { v[i] = definition.params[i].spec.clamped(v[i]) }
        guard v != values || x != extras else { return }
        let old = values
        values = v
        extras = x
        changed?()
        let changes = v.indices.compactMap { i -> (ParameterID, Double)? in
            v[i] != old[i] && definition.params[i].automatable ? (definition.params[i].spec.id, v[i]) : nil
        }
        // Inside a gesture (a zone knob turning) the whole turn is one undo step.
        if inGesture { gestureLabel = "\(definition.name.capitalized) \(label)" }
        onEdit?(inGesture ? .changed : .discrete, "\(definition.name.capitalized) \(label)", changes)
    }

    func beginGesture() {
        guard !inGesture else { return }
        inGesture = true
        gestureLabel = definition.name.capitalized
        onEdit?(.began, gestureLabel, [])
    }

    func endGesture() {
        guard inGesture else { return }
        inGesture = false
        onEdit?(.ended, gestureLabel, [])
    }

    /// Values moved from outside with no undo step and nothing saved: Insta-Master's hands on the
    /// controls (Model/Session+InstaMaster.swift). The face and the sound follow; the song keeps
    /// what it has, and `replace` with the song's state ends it. The plug-in's own reactions to an
    /// edit (`KitDefinition.onChange`) don't run: it is a show of the setting already made.
    func perform(_ v: [Double]) {
        guard v.count == values.count else { return }
        let c = v.indices.map { definition.params[$0].spec.clamped(v[$0]) }
        guard c != values else { return }
        values = c
        performed?()
    }
    var performed: (() -> Void)?
    /// The control Insta-Master's hand is on (its parameter ID), nil when none: the face shows
    /// the page and controls it is on (UI/PluginWebFace.swift).
    let hand = CurrentValueSubject<String?, Never>(nil)

    /// A whole state (restore, undo, redo).
    func replace(_ state: KitState?) {
        values = definition.values(from: state)
        extras = state?.extras ?? KitExtras()
        changed?()
    }

    var state: KitState { definition.state(values: values, extras: extras) }
}

// MARK: Instance

final class KitInstance: StockInstance, StockProjectState, StockNotesPage {
    let definition: KitDefinition
    /// The slot instance whose track's notes the face edits (PITCHLINE): set by the engine, nil
    /// where the plug-in has no notes.
    var notesInstanceID: UUID?
    /// The rack slot this instance plays in (set by the engine): the face's SIDECHAIN menu
    /// (WIRETAP) sets that slot's key source.
    var slotInstanceID: UUID?
    /// Set by the engine: the graph must be built again (a plug-in's latency changed: OUTPOST).
    var graphChanged: (() -> Void)?
    let model: KitModel
    let mailbox: KitMailbox
    private(set) var processor: KitEffectProcessor?
    private(set) var synth: KitSynthHost?
    private let readout = StockReadoutCoalescer()
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }
    var stateEdited: ((Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    private var synced: Data?
    private var automationTimer: Timer?
    private var lastAutomated: [Double] = []
    /// Anything a plug-in's `onChange` wants to keep between calls (designed kernels, loaded
    /// samples and the keys they were made for).
    var cache: [String: Any] = [:]
    /// The engine's sample rate (for main-thread designs).
    var sampleRate: Double { KitHost.sampleRate }

    init(_ d: KitDefinition) {
        definition = d
        model = KitModel(d)
        mailbox = KitMailbox(values: d.defaults)
        if let make = d.makeEffect { processor = KitEffectProcessor(typeID: d.typeID, index: d.index, dsp: make(), mailbox: mailbox, stereoField: d.stereoField) }
        if let make = d.makeSynth { synth = KitSynthHost(index: d.index, dsp: make(), mailbox: mailbox) }
        let readout = self.readout
        model.report = { readout.report($0, $1) }
        model.changed = { [weak self] in
            guard let self else { return }
            self.mailbox.publish(self.model.values)
            self.definition.onChange?(self)
        }
        model.performed = { [weak self] in
            guard let self else { return }
            self.mailbox.publish(self.model.values)
        }
        model.onEdit = { [weak self] phase, label, changes in
            guard let self, let data = self.model.state.encoded() else { return }
            self.synced = data
            self.stateEdited?(data, phase, label, changes)
        }
        if d.onChange != nil {
            // Automation moves the values the audio runs with; designs that live on the main
            // thread (kernels) follow them ten times a second.
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.automationTick() }
            RunLoop.main.add(t, forMode: .common)
            automationTimer = t
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.definition.onChange?(self)
        }
        cameBackWatch = NotificationCenter.default.addObserver(forName: SampleReferences.cameBack, object: nil, queue: .main) { [weak self] note in
            guard let names = note.object as? Set<String> else { return }
            self?.samplesCameBack(names)
        }
    }

    deinit {
        if let cameBackWatch { NotificationCenter.default.removeObserver(cameBackWatch) }
        automationTimer?.invalidate()
    }

    /// Referenced sounds this plug-in uses are reachable again (drive plugged in, relinked,
    /// Model/SampleReferences.swift): what was loaded from them is forgotten and loaded again.
    private var cameBackWatch: NSObjectProtocol?
    private func samplesCameBack(_ names: Set<String>) {
        let mentions: (String) -> Bool = { s in names.contains { s.contains($0) } }
        guard model.extras.strings.values.contains(where: mentions) else { return }
        for (key, value) in cache {
            if let s = value as? String, key == "designKey" || mentions(s) { cache[key] = nil }
            (value as? KitSampleReloading)?.reloadSamples()
        }
        definition.onChange?(self)
    }

    private func automationTick() {
        let a = mailbox.automatedNow()
        let same = a.count == lastAutomated.count && zip(a, lastAutomated).allSatisfy { ($0.isNaN && $1.isNaN) || $0 == $1 }
        guard !same else { return }
        lastAutomated = a
        definition.onChange?(self)
    }

    /// The values as the audio plays them (automation over the face's values).
    var playingValues: [Double] {
        let a = mailbox.automatedNow()
        return model.values.indices.map { i in i < a.count && !a[i].isNaN ? a[i] : model.values[i] }
    }

    func playing(_ id: String) -> Double { playingValues[definition.i(id)] }

    var audioProcessor: AudioProcessor? { processor }
    var instrument: StockInstrument? { synth }

    func stateData() -> Data? { model.state.encoded() }

    func restore(_ data: Data) {
        guard let s = KitState.decoded(data) else { return }
        synced = data
        model.replace(s)
    }

    func projectStateChanged(_ data: Data?) {
        guard data != synced else { return }
        synced = data
        model.replace(KitState.decoded(data))
    }

    func automatedParameters(_ ids: Set<ParameterID>) {
        mailbox.setAutomated(definition.params.map { ids.contains($0.spec.id) })
    }

    @MainActor func makeFace() -> AnyView {
        // The native face (UI/NativeFaceView.swift) where one is built, else the approved web face
        // (UI/PluginWebFace.swift).
        if NativeFaces.has(definition.name) { return AnyView(NativeKitFace(instance: self)) }
        if PluginFaceDesigns.has(definition) { return AnyView(KitWebFace(instance: self)) }
        if let face = definition.face { return face(self) }
        return AnyView(KitFace(instance: self))
    }

    /// Main thread: takes an audio file in (referenced or copied, QuickSamplerHost.importFile; the
    /// caller has its scope open) and hands it to the plug-in. `scope`: its Sample Folder's bookmark.
    func importAudio(_ url: URL, scope: Data? = nil) {
        guard let name = QuickSamplerHost.importFile(url, scope: scope) else { model.status = "Couldn't read \(url.lastPathComponent)"; return }
        definition.onImport?(self, name, url.deletingPathExtension().lastPathComponent)
    }

    /// Main thread: builds a DSP object off the main thread (FIR designs take a few ms) and hands
    /// it over when done. The newest request wins; a request for the key already built does nothing.
    /// `done` runs on the main thread after the hand-over (status lines, overviews).
    func design(_ key: String, _ work: @escaping () -> AnyObject, done: ((AnyObject) -> Void)? = nil) {
        guard cache["designKey"] as? String != key else { return }
        cache["designKey"] = key
        let generation = (cache["designGeneration"] as? Int ?? 0) + 1
        cache["designGeneration"] = generation
        designLatest.withLock { designLatestValue = generation }
        KitInstance.designQueue.async { [weak self] in
            // Skipped when a newer request is already waiting (a knob still turning).
            guard let self, self.designLatest.withLock({ self.designLatestValue == generation }) else { return }
            let object = work()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.cache["designGeneration"] as? Int == generation else { return }
                self.hand(object)
                done?(object)
            }
        }
    }
    private let designLatest = NSLock()
    private var designLatestValue = 0
    private static let designQueue = DispatchQueue(label: "DAWBREAKER.KitDesign", qos: .userInitiated)

    /// Main thread: play a note from the face (keyboard, drum pads).
    func noteOn(_ note: Int, velocity: Int = 100) {
        mailbox.audition(0x90, UInt8(min(max(note, 0), 127)), UInt8(min(max(velocity, 1), 127)))
    }
    func noteOff(_ note: Int) { mailbox.audition(0x80, UInt8(min(max(note, 0), 127)), 0) }

    /// Main thread: give the DSP a prepared object.
    func hand(_ object: AnyObject) { mailbox.hand(object) }
}

/// The engine's sample rate as main-thread designs read it.
enum KitHost {
    static var sampleRate: Double { QuickSamplerHost.engine?.sampleRate ?? 48_000 }
}
