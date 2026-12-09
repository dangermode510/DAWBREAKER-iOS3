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
        b.q = b.shape.hasGain && b.shape != .bell ? 0.707 : (b.shape.hasSlope ? 0.707 : 1.0)
        update(label: "Add EQ band") { $0.bands[i] = b }
        selected = i
        report?("BAND \(i + 1)", "\(b.shape.label) · \(Self.hz(b.frequency))")
        return i
    }

    func removeBand(_ index: Int) {
        guard patch.bands.indices.contains(index) else { return }
        if soloBand == index { soloBand = nil }
        update(label: "Delete EQ band") { $0.bands[index] = PrismBand() }
        if selected == index { selected = usedBands.last }
    }

    /// Moves bands together from where a drag started: frequency by octaves, gain by dB
    /// (bands without gain scale their Q instead, as when one is dragged on its own).
    func moveBands(_ starts: [Int: PrismBand], octaves: Double, gain: Double, qFactor: Double, snapToNote: Bool) {
        update(label: starts.count > 1 ? "Move EQ bands" : "Move EQ band") { p in
            for (i, b) in starts where p.bands.indices.contains(i) {
                var f = b.frequency * pow(2, octaves)
                if snapToNote { f = PrismNotes.snapped(f) }
                p.bands[i].frequency = f
                if b.shape.hasGain { p.bands[i].gain = b.gain + gain } else { p.bands[i].q = b.q * qFactor }
            }
        }
        if let s = selected, starts[s] != nil {
            report?(starts.count > 1 ? "\(starts.count) BANDS" : "BAND \(s + 1) FREQ", Self.hz(patch.bands[s].frequency))
        }
    }

    /// GAIN INVERT: every given band's gain (and dynamic range) flips sign.
    func invertGains(_ indices: Set<Int>) {
        guard !indices.isEmpty else { return }
        update(label: "Invert EQ gains") { p in
            for i in indices where p.bands.indices.contains(i) && p.bands[i].used {
                p.bands[i].gain = -p.bands[i].gain
                p.bands[i].dynamicRange = -p.bands[i].dynamicRange
            }
        }
        report?("GAIN INVERT", "\(indices.count) BAND\(indices.count == 1 ? "" : "S")")
    }

    func setEnabled(_ indices: Set<Int>, _ on: Bool) {
        update(label: on ? "EQ bands on" : "EQ bands off") { p in for i in indices where p.bands.indices.contains(i) { p.bands[i].enabled = on } }
    }

    func removeBands(_ indices: Set<Int>) {
        if let s = soloBand, indices.contains(s) { setSolo(nil) }
        update(label: indices.count > 1 ? "Delete EQ bands" : "Delete EQ band") { p in
            for i in indices where p.bands.indices.contains(i) { p.bands[i] = PrismBand() }
        }
        multi = []
        selected = usedBands.last
    }

    /// Puts fitted bands (EQ MATCH, SKETCH) in free slots, or in place of every band. One undo step.
    @discardableResult
    func addFitted(_ fitted: [PrismFitBand], replacing: Bool, label: String) -> Int {
        var p = patch
        if replacing { for i in p.bands.indices { p.bands[i] = PrismBand() } }
        var placed: [Int] = []
        for f in fitted {
            guard let i = p.bands.firstIndex(where: { !$0.used }) else { break }
            p.bands[i] = f.band
            placed.append(i)
        }
        guard !placed.isEmpty || replacing else { return 0 }
        update(label: label) { $0 = p }
        select(placed)
        report?(label.uppercased(), "\(placed.count) BAND\(placed.count == 1 ? "" : "S")")
        return placed.count
    }

    // MARK: A / B

    /// The settings A/B swaps to (the other side), or this patch when nothing was stored yet.
    private var otherSide: PrismPatch {
        guard let data = patch.compareOther, let p = try? JSONDecoder().decode(PrismPatch.self, from: data) else { return patch.withoutCompare }
        return p
    }

    /// Switches between A and B. The side left behind is kept for the next switch.
    func swapAB() {
        let here = patch.withoutCompare
        var next = otherSide
        next.compareB = !patch.compareB
        next.compareOther = here.encodedSorted()
        update(label: next.compareB ? "EQ compare B" : "EQ compare A") { $0 = next }
        if let s = selected, !patch.bands[s].used { selected = nil }
        multi = []
        report?("COMPARE", next.compareB ? "B" : "A")
    }

    /// Copies the side playing now onto the other one.
    func copyToOtherSide() {
        let here = patch.withoutCompare
        update(label: "EQ copy \(patch.compareB ? "B to A" : "A to B")") { $0.compareOther = here.encodedSorted() }
        report?("COMPARE", patch.compareB ? "B → A" : "A → B")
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

    /// Frequency with its note: "440 Hz · A4".
    static func hzNote(_ f: Double) -> String { hz(f) + " · " + PrismNotes.name(f) }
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

    /// The approved face, drawn by its approved code (UI/PluginWebFace.swift).
    @MainActor func makeFace() -> AnyView {
        AnyView(PluginWebFace(PrismEQStock.descriptor.displayName) { PrismFaceSource(self) })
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
