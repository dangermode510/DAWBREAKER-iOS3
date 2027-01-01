// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - PRISM EQ as a built-in audio effect
//
// Danger Audio's stock parametric EQ: up to 24 bands on an interactive spectrum display.
// The face edits a `PrismPatch` (its own parameter map: `PrismBand` / `PrismPatch` in
// Engine/PrismEQDSP.swift, ranges enforced by `sanitize()`), every edit is posted to the
// DSP's mailbox, and the patch is the state saved with the project.

/// What a drag on the display does: edit bands (and lasso several), draw a curve, or grab
/// a peak of the spectrum.
enum PrismTool: Int { case edit, sketch, grab }

/// The face's model. Main thread.
final class PrismEQModel: ObservableObject {
    @Published private(set) var patch = PrismPatch()
    @Published var selected: Int? {
        didSet { if let s = selected, !multi.contains(s), !multi.isEmpty { multi = [] } }
    }
    /// Bands selected together with `selected` (a lasso, or a fit). Drags move them all.
    @Published var multi: Set<Int> = []
    @Published var tool: PrismTool = .edit
    /// The analyzer holds its picture.
    @Published var frozen = false
    /// The other PRISM EQs list beside the display.
    @Published var showInstances = false
    /// The EQ MATCH panel replaces the band editor.
    @Published var matchOpen = false
    /// Other PRISM EQs (slot IDs) whose spectrum is drawn over this one's.
    @Published var overlays: Set<UUID> = []
    @Published private(set) var soloBand: Int?
    /// Set by the instance: hands every new patch to the DSP.
    var publish: ((PrismPatch, Int?) -> Void)?
    /// Set by the instance: the control bar's readout.
    var report: ((String, String) -> Void)?
    /// Set by the instance: every edit made on the face (for undo, save and latch automation).
    var onEdit: ((PrismPatch, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    /// A drag or knob turn in progress: its moves become one undo step.
    private(set) var inGesture = false
    private var gestureLabel = "PRISM EQ"

    var usedBands: [Int] { patch.bands.indices.filter { patch.bands[$0].used } }

    /// Every selected band (the main one and the rest of a multi-selection).
    var selection: Set<Int> {
        var s = multi.filter { patch.bands.indices.contains($0) && patch.bands[$0].used }
        if let selected { s.insert(selected) }
        return s
    }

    /// Selects several bands at once (the first one is the band the editor shows).
    func select(_ bands: [Int]) {
        let used = bands.filter { patch.bands.indices.contains($0) && patch.bands[$0].used }.sorted()
        multi = Set(used)
        selected = used.first
        if used.count <= 1 { multi = [] }
    }

    func update(label: String = "PRISM EQ", _ body: (inout PrismPatch) -> Void) {
        var p = patch
        body(&p)
        p.sanitize()
        guard p != patch else { return }
        let old = patch
        patch = p
        publish?(patch, soloBand)
        if inGesture { gestureLabel = label }
        onEdit?(patch, inGesture ? .changed : .discrete, label, PrismParam.changes(from: old, to: p))
    }

    /// A drag or knob turn starts: everything until `endGesture` is one undo step.
    func beginGesture() {
        guard !inGesture else { return }
        inGesture = true
        gestureLabel = "PRISM EQ"
        onEdit?(patch, .began, gestureLabel, [])
    }

    func endGesture() {
        guard inGesture else { return }
        inGesture = false
        onEdit?(patch, .ended, gestureLabel, [])
    }

    /// Edits one band and reports the control that moved.
    func setBand(_ index: Int, _ name: String? = nil, _ body: (inout PrismBand) -> Void) {
        guard patch.bands.indices.contains(index) else { return }
        update(label: "EQ band \(index + 1)" + (name.map { " \($0.lowercased())" } ?? "")) { body(&$0.bands[index]) }
        if let name { report?("BAND \(index + 1) \(name)", Self.readout(name, patch.bands[index])) }
    }

    /// Loads a whole patch from the face (reset, starter): one undo step.
    func load(_ p: PrismPatch, label: String) {
        let selectedBefore = selected
        update(label: label) { $0 = p }
        if let s = selectedBefore, !patch.bands[s].used { selected = nil }
    }

    /// Replaces the whole patch (restore, reset).
    func replace(_ p: PrismPatch) {
        var p = p
        p.sanitize()
        patch = p
        if let s = selected, !p.bands[s].used { selected = nil }
        multi = multi.filter { p.bands[$0].used }
        soloBand = nil
        publish?(patch, nil)
    }

    /// Adds a band in the first free slot. The shape follows where it lands: a cut at the
    /// edges, a shelf near them, a bell in between.
    @discardableResult
    func addBand(frequency: Double, gain: Double) -> Int? {
        guard let i = patch.bands.firstIndex(where: { !$0.used }) else { return nil }
        var b = PrismBand()
        b.used = true
        b.frequency = frequency
        b.shape = Self.defaultShape(for: frequency)
        b.gain = b.shape.hasGain ? gain : 0
        b.q = PrismBand.newBandQ
        update(label: "Add EQ band") { $0.bands[i] = b }
        selected = i
        report?("BAND \(i + 1)", "\(b.shape.label) · \(Self.hz(b.frequency))")
        return i
    }

    func setEnabled(_ indices: Set<Int>, _ on: Bool) {
        update(label: on ? "EQ bands on" : "EQ bands off") { p in for i in indices where p.bands.indices.contains(i) { p.bands[i].enabled = on } }
    }

    // MARK: A / B

    /// The settings A/B swaps to (the other side), or this patch when nothing was stored yet.
    private var otherSide: PrismPatch {
        guard let data = patch.compareOther, let p = try? JSONDecoder().decode(PrismPatch.self, from: data) else { return patch.withoutCompare }
        return p
    }

    func setSolo(_ index: Int?) {
        guard soloBand != index else { return }
        soloBand = index
        publish?(patch, index)
    }

    static func defaultShape(for frequency: Double) -> PrismShape {
        if frequency < 35 { return .lowCut }
        if frequency < 90 { return .lowShelf }
        if frequency > 16_000 { return .highCut }
        if frequency > 9_000 { return .highShelf }
        return .bell
    }

    // MARK: Readouts

    static func hz(_ f: Double) -> String {
        f >= 10_000 ? String(format: "%.1f kHz", f / 1000) : f >= 1000 ? String(format: "%.2f kHz", f / 1000) : String(format: "%.0f Hz", f)
    }
    static func db(_ g: Double) -> String { String(format: "%+.1f dB", g) }
    /// Output pan: "C", "L 40", "R 100".
    static func pan(_ v: Double) -> String {
        let n = Int((abs(v) * 100).rounded())
        return n == 0 ? "C" : (v < 0 ? "L \(n)" : "R \(n)")
    }
    /// Latency readout: "0 SAMPLES" or "5120 SAMPLES · 107 ms".
    static func latency(_ samples: Int, sampleRate: Double) -> String {
        samples == 0 ? "0 SAMPLES" : "\(samples) SAMPLES · " + String(format: "%.0f ms", Double(samples) / max(sampleRate, 1) * 1000)
    }
    /// RANGE key labels, one per display range.
    static let rangeLabels = PrismPatch.displayRanges.map { String(Int($0)) }
    static func q(_ q: Double) -> String { q >= 10 ? String(format: "%.1f", q) : String(format: "%.2f", q) }

    static func readout(_ name: String, _ b: PrismBand) -> String {
        switch name {
        case "FREQ": return hz(b.frequency)
        case "GAIN": return db(b.gain)
        case "Q": return q(b.q)
        case "SLOPE": return PrismBand.slopeLabel(b.slope)
        case "SHAPE": return b.shape.label
        case "PLACE": return b.placement.short
        case "THRESH": return String(format: "%.1f dB", b.threshold)
        case "RANGE": return db(b.dynamicRange)
        case "DYN": return b.dynamic ? "ON" : "OFF"
        case "KEY": return b.externalKey ? "EXT (SIDECHAIN)" : "IN"
        case "SPECTRAL": return b.spectral ? "ON" : "OFF"
        case "RESONANCE": return b.resonance ? "ON" : "OFF"
        case "DENSITY": return String(format: "%.0f%%", b.spectralDensity)
        case "ON": return b.enabled ? "ON" : "OFF"
        default: return ""
        }
    }
}

/// Every PRISM EQ that is alive (the instance list, overlays and EQ MATCH's references).
final class PrismEQRegistry {
    static let shared = PrismEQRegistry()
    private struct Entry { weak var instance: PrismEQInstance? }
    private let lock = NSLock()
    private var entries: [Entry] = []

    func add(_ instance: PrismEQInstance) {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll { $0.instance == nil }
        entries.append(Entry(instance: instance))
    }

    /// The live instances that play in a slot (have an ID), oldest first.
    var instances: [PrismEQInstance] {
        lock.lock(); defer { lock.unlock() }
        return entries.compactMap { $0.instance }.filter { $0.instanceID != nil }
    }

    func instance(_ id: UUID) -> PrismEQInstance? { instances.first { $0.instanceID == id } }
}

final class PrismEQInstance: StockInstance, StockProjectState {
    let model: PrismEQModel
    /// The open face's live input.
    let faceTap = KitFaceTap()
    lazy var processor = PrismEQProcessor(faceTap: faceTap)
    private let readout = StockReadoutCoalescer()
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }
    var stateEdited: ((Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    /// The state the project holds as far as this instance knows (nil = never edited).
    private var synced: Data?

    init() {
        model = PrismEQModel()
        let processor = self.processor, readout = self.readout
        model.publish = { patch, solo in processor.publish(patch, solo: solo) }
        model.report = { name, value in readout.report(name, value) }
        model.onEdit = { [weak self] patch, phase, label, changes in
            guard let self, let data = PrismEQStock.encode(patch) else { return }
            self.synced = data
            self.stateEdited?(data, phase, label, changes)
        }
        processor.publish(model.patch, solo: nil)
        // LINEAR PHASE on / off or a new RESOLUTION: the graph is rebuilt so the slot's dry path
        // and the mixer's delay compensation follow the new latency.
        processor.onLatencyChange = { [weak self] in
            DispatchQueue.main.async { self?.latencyChanged?() }
        }
        PrismEQRegistry.shared.add(self)
    }

    /// Set by the engine: the processor's latency changed.
    var latencyChanged: (() -> Void)?
    /// Set by the engine: the slot this instance plays in (the face's sidechain menu).
    var instanceID: UUID?

    func projectStateChanged(_ data: Data?) {
        guard data != synced else { return }
        if let data {
            guard let patch = try? JSONDecoder().decode(PrismPatch.self, from: data) else { return }
            synced = data
            model.replace(patch)
        } else {
            // Undone back to before the first edit: a fresh, flat EQ.
            synced = nil
            model.replace(PrismPatch())
        }
    }

    func automatedParameters(_ ids: Set<ParameterID>) {
        processor.mailbox.setAutomated(ids)
    }

    var audioProcessor: AudioProcessor? { processor }
    var instrument: StockInstrument? { nil }

    func stateData() -> Data? {
        PrismEQStock.encode(model.patch)
    }

    func restore(_ data: Data) {
        guard let patch = try? JSONDecoder().decode(PrismPatch.self, from: data) else { return }
        synced = data
        model.replace(patch)
    }

    /// Its native face (Model/NativeFacePrism.swift, UI/NativeFaceView.swift).
    @MainActor func makeFace() -> AnyView {
        AnyView(NativePrismFace(instance: self))
    }
}

enum PrismEQStock {
    static let descriptor = StockDescriptor(
        typeID: PrismEQProcessor.stockTypeID,
        displayName: "PRISM EQ",
        subtitle: "Parametric EQ · 24 bands, dynamic + spectral resonance, natural / linear phase, EQ match, sketch, analyzer",
        kind: .audioEffect,
        category: .eq,
        searchTags: ["eq", "equalizer", "parametric", "parametric eq", "dynamic eq", "mid side", "analyzer",
                     "shelf", "low cut", "high cut", "filter", "notch", "tilt", "linear phase", "sidechain", "side chain", "ducking eq",
                     "natural phase", "spectral", "spectral dynamics", "resonance suppression", "de-harsh", "eq match", "match eq", "sketch", "brickwall",
                     "all pass", "flat tilt", "auto gain", "character", "saturation", "piano", "collision"],
        make: { PrismEQInstance() },
        automation: StockAutomation(
            specs: { data in PrismParam.specs(for: PrismEQStock.patch(from: data)) },
            spec: { PrismParam.spec($0) },
            value: { id, data in PrismParam.index(of: id).map { PrismParam.value($0, in: PrismEQStock.patch(from: data)) } }
        )
    )

    /// One encoding everywhere, so the project's copy and the instance's compare equal.
    static func encode(_ patch: PrismPatch) -> Data? { patch.encodedSorted() }

    static func patch(from data: Data?) -> PrismPatch { PrismPatch.decoded(data) }
}

// MARK: - The native face's controls

/// Every control PRISM EQ's native face (Model/NativeFacePrism.swift) reads and moves: the
/// automatable band fields under their own ids (`PrismParam`), and the ones only the face sets
/// (a band in use, Spectral, density, attack, release, listen, the detector's options, the EQ's
/// modes). Values read from and written to the patch; Listen is the model's solo.
enum PrismFaceSpecs {
    /// The face-only band fields, after the automatable ones.
    static let bandFields: [(word: String, spec: (ParameterID) -> ParameterSpec)] = [
        ("used", { .toggle($0, label: "IN USE") }),
        ("spec", { .toggle($0, label: "SPECTRAL") }),
        ("dens", { ParameterSpec(id: $0, label: "SPECTRAL DENSITY", minimum: 0, maximum: 100, defaultValue: 50, unit: .percent) }),
        ("attack", { ParameterSpec(id: $0, label: "ATTACK", minimum: 0, maximum: 100, defaultValue: 50, unit: .percent) }),
        ("release", { ParameterSpec(id: $0, label: "RELEASE", minimum: 0, maximum: 100, defaultValue: 50, unit: .percent) }),
        ("solo", { .toggle($0, label: "LISTEN") }),
        ("auto", { .toggle($0, label: "Auto Threshold") }),
        ("free", { .steps($0, label: "Sidechain Triggering", names: ["Band", "Free"]) }),
        ("low", { ParameterSpec(id: $0, label: "Sidechain Low Frequency", minimum: PrismBand.minFrequency, maximum: PrismBand.maxFrequency,
                                defaultValue: 20, unit: .hertz, taper: .logarithmic) }),
        ("high", { ParameterSpec(id: $0, label: "Sidechain High Frequency", minimum: PrismBand.minFrequency, maximum: PrismBand.maxFrequency,
                                 defaultValue: 20_000, unit: .hertz, taper: .logarithmic) }),
        ("tilt", { .toggle($0, label: "Spectral Tilt", defaultOn: true) }),
        ("reson", { .toggle($0, label: "Resonance Mode") }),
    ]

    static let globals: [ParameterSpec] = [
        .steps("prismeq.phase", label: "Phase", names: ["Zero Latency", "Natural Phase", "Linear Phase"]),
        .steps("prismeq.resol", label: "Linear Phase Resolution", names: ["Low", "Medium", "High", "Max"], defaultIndex: 1),
        .steps("prismeq.char", label: "Character", names: ["Clean", "Subtle", "Warm"]),
        .steps("prismeq.analyzer", label: "Analyzer", names: ["Off", "Pre", "Post", "Pre + Post"], defaultIndex: 3),
        .steps("prismeq.analyzerrange", label: "Analyzer Range", names: PrismPatch.analyzerRanges, defaultIndex: 1),
        .steps("prismeq.view", label: "EQ Gain Range", names: PrismPatch.displayRanges.map { "±\(Int($0)) dB" }, defaultIndex: 2),
        .toggle("prismeq.autogain", label: "Auto Gain"),
        .toggle("prismeq.gainq", label: "Gain-Q"),
        .toggle("prismeq.invert", label: "Polarity Invert"),
    ]

    /// Every spec the face can touch, all 24 bands.
    static let all: [ParameterSpec] = {
        var out: [ParameterSpec] = []
        for b in 0..<PrismPatch.bandCount {
            for f in PrismParam.Field.allCases {
                let id = PrismParam.id(band: b, f)
                // KEY EXT reads as a menu item in the face's options menu.
                if f == .key { out.append(.toggle(id, label: "External Side Chain Key")) } else if let s = PrismParam.spec(id) { out.append(s) }
            }
            for (word, make) in bandFields { out.append(make(ParameterID("prismeq.\(b + 1).\(word)"))) }
        }
        for g in [PrismParam.output, PrismParam.scale, PrismParam.pan] { if let s = PrismParam.spec(g) { out.append(s) } }
        return out + globals
    }()

    /// "prismeq.3.attack" → (2, "attack"); nil for the EQ-wide ones.
    static func bandField(_ id: String) -> (band: Int, word: String)? {
        let parts = id.split(separator: ".")
        guard parts.count == 3, parts[0] == "prismeq", let n = Int(parts[1]), n >= 1, n <= PrismPatch.bandCount else { return nil }
        return (n - 1, String(parts[2]))
    }

    static func value(_ id: String, _ p: PrismPatch, solo: Int?) -> Double? {
        if let i = PrismParam.index(of: ParameterID(id)) { return PrismParam.value(i, in: p) }
        if let f = bandField(id) {
            let b = f.band, band = p.bands[b]
            switch f.word {
            case "used": return band.used ? 1 : 0
            case "spec": return band.spectral ? 1 : 0
            case "dens": return band.spectralDensity
            case "attack": return band.attack
            case "release": return band.release
            case "solo": return solo == b ? 1 : 0
            case "auto": return band.autoThreshold ? 1 : 0
            case "free": return band.triggerFree ? 1 : 0
            case "low": return band.triggerLow
            case "high": return band.triggerHigh
            case "tilt": return band.spectralTilt ? 1 : 0
            case "reson": return band.resonance ? 1 : 0
            default: return nil
            }
        }
        switch id {
        case "prismeq.phase": return p.linearPhase ? 2 : p.naturalPhase ? 1 : 0
        case "prismeq.resol": return Double(p.resolution)
        case "prismeq.char": return Double(p.character)
        case "prismeq.analyzer": return Double(p.analyzer)
        case "prismeq.analyzerrange": return Double(p.analyzerRange)
        case "prismeq.view": return Double(PrismPatch.displayRanges.firstIndex(of: p.displayRange) ?? 2)
        case "prismeq.autogain": return p.autoGain ? 1 : 0
        case "prismeq.gainq": return p.gainQ ? 1 : 0
        case "prismeq.invert": return p.invert ? 1 : 0
        default: return nil
        }
    }

    /// Sets one control in the patch (Listen is the model's, not the patch's: not here).
    static func set(_ id: String, _ v: Double, in p: inout PrismPatch) {
        let on = v >= 0.5
        if let i = PrismParam.index(of: ParameterID(id)) {
            PrismParam.set(i, v, in: &p)
            // Spectral dynamics need the band dynamic.
            if let f = bandField(id), f.word == "dyn", !on { p.bands[f.band].spectral = false }
            return
        }
        if let f = bandField(id) {
            let b = f.band
            switch f.word {
            case "used":
                if on {
                    // Activate a fresh slot without resetting an active or explicitly set Q.
                    if !p.bands[b].used && p.bands[b].q == PrismBand().q { p.bands[b].q = PrismBand.newBandQ }
                    p.bands[b].used = true
                } else { p.bands[b] = PrismBand() }
            case "spec":
                p.bands[b].spectral = on
                if on { p.bands[b].dynamic = true }
            case "dens": p.bands[b].spectralDensity = v
            case "attack": p.bands[b].attack = v
            case "release": p.bands[b].release = v
            case "auto": p.bands[b].autoThreshold = on
            case "free": p.bands[b].triggerFree = on
            case "low": p.bands[b].triggerLow = min(v, p.bands[b].triggerHigh / 1.1)
            case "high": p.bands[b].triggerHigh = max(v, p.bands[b].triggerLow * 1.1)
            case "tilt": p.bands[b].spectralTilt = on
            case "reson": p.bands[b].resonance = on
            default: break
            }
            return
        }
        switch id {
        case "prismeq.phase": p.linearPhase = v >= 1.5; p.naturalPhase = v >= 0.5 && v < 1.5
        case "prismeq.resol": p.resolution = Int(v.rounded())
        case "prismeq.char": p.character = Int(v.rounded())
        case "prismeq.analyzer": p.analyzer = Int(v.rounded())
        case "prismeq.analyzerrange": p.analyzerRange = min(max(Int(v.rounded()), 0), PrismPatch.analyzerBottoms.count - 1)
        case "prismeq.view":
            let i = min(max(Int(v.rounded()), 0), PrismPatch.displayRanges.count - 1)
            p.displayRange = PrismPatch.displayRanges[i]
        case "prismeq.autogain": p.autoGain = on
        case "prismeq.gainq": p.gainQ = on
        case "prismeq.invert": p.invert = on
        default: break
        }
    }

    /// Both Free cutoffs from one center drag. Set them together before enforcing the band
    /// bounds: sequentially clamping each endpoint would shorten the window at large moves.
    static func setFreeRange(_ band: Int, low: Double, high: Double, in p: inout PrismPatch) {
        guard p.bands.indices.contains(band) else { return }
        p.bands[band].triggerLow = low
        p.bands[band].triggerHigh = high
        p.bands[band].sanitize()
    }

    /// Readouts that aren't the stored number: attack and release in ms for the band's frequency.
    static func text(_ id: String, _ v: Double, _ p: PrismPatch) -> String? {
        guard let f = bandField(id), f.word == "attack" || f.word == "release" else { return nil }
        var band = p.bands[f.band]
        if f.word == "attack" { band.attack = v } else { band.release = v }
        let ms = f.word == "attack" ? band.attackMs : band.releaseMs
        return ms < 10 ? String(format: "%.1f ms", ms) : String(format: "%.0f ms", ms)
    }
}
