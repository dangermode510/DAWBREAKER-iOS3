// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - PRISM EQ as a built-in audio effect
//
// Danger Audio's stock parametric EQ: up to 24 bands on an interactive spectrum display.
// The face edits a `PrismPatch` (its own parameter map: `PrismBand` / `PrismPatch` in
// Engine/PrismEQDSP.swift, ranges enforced by `sanitize()`), every edit is posted to the
// DSP's mailbox, and the patch is the state saved with the project.

/// The face's model. Main thread.
final class PrismEQModel: ObservableObject {
    @Published private(set) var patch = PrismPatch()
    @Published var selected: Int?
    @Published private(set) var soloBand: Int?
    /// Set by the instance: hands every new patch to the DSP.
    var publish: ((PrismPatch, Int?) -> Void)?
    /// Set by the instance: the control bar's readout.
    var report: ((String, String) -> Void)?

    var usedBands: [Int] { patch.bands.indices.filter { patch.bands[$0].used } }

    func update(_ body: (inout PrismPatch) -> Void) {
        var p = patch
        body(&p)
        p.sanitize()
        guard p != patch else { return }
        patch = p
        publish?(patch, soloBand)
    }

    /// Edits one band and reports the control that moved.
    func setBand(_ index: Int, _ name: String? = nil, _ body: (inout PrismBand) -> Void) {
        guard patch.bands.indices.contains(index) else { return }
        update { body(&$0.bands[index]) }
        if let name { report?("BAND \(index + 1) \(name)", Self.readout(name, patch.bands[index])) }
    }

    /// Replaces the whole patch (restore, reset).
    func replace(_ p: PrismPatch) {
        var p = p
        p.sanitize()
        patch = p
        if let s = selected, !p.bands[s].used { selected = nil }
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
        update { $0.bands[i] = b }
        selected = i
        report?("BAND \(i + 1)", "\(b.shape.label) · \(Self.hz(b.frequency))")
        return i
    }

    func removeBand(_ index: Int) {
        guard patch.bands.indices.contains(index) else { return }
        if soloBand == index { soloBand = nil }
        update { $0.bands[index] = PrismBand() }
        if selected == index { selected = usedBands.last }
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
    static func q(_ q: Double) -> String { q >= 10 ? String(format: "%.1f", q) : String(format: "%.2f", q) }

    static func readout(_ name: String, _ b: PrismBand) -> String {
        switch name {
        case "FREQ": return hz(b.frequency)
        case "GAIN": return db(b.gain)
        case "Q": return q(b.q)
        case "SLOPE": return "\(b.slope) dB/oct"
        case "SHAPE": return b.shape.label
        case "PLACE": return b.placement.short
        case "THRESH": return String(format: "%.1f dB", b.threshold)
        case "RANGE": return db(b.dynamicRange)
        case "DYN": return b.dynamic ? "ON" : "OFF"
        case "ON": return b.enabled ? "ON" : "OFF"
        default: return ""
        }
    }
}

final class PrismEQInstance: StockInstance {
    let model: PrismEQModel
    let processor = PrismEQProcessor()
    private let readout = StockReadoutCoalescer()
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }

    init() {
        model = PrismEQModel()
        let mailbox = processor.mailbox, readout = self.readout
        model.publish = { patch, solo in mailbox.publish(patch, solo: solo) }
        model.report = { name, value in readout.report(name, value) }
        mailbox.publish(model.patch, solo: nil)
    }

    var audioProcessor: AudioProcessor? { processor }
    var instrument: StockInstrument? { nil }

    func stateData() -> Data? {
        try? JSONEncoder().encode(model.patch)
    }

    func restore(_ data: Data) {
        guard let patch = try? JSONDecoder().decode(PrismPatch.self, from: data) else { return }
        model.replace(patch)
    }

    @MainActor func makeFace() -> AnyView {
        AnyView(PrismEQFace(model: model, processor: processor))
    }
}

enum PrismEQStock {
    static let descriptor = StockDescriptor(
        typeID: "danger.prismeq",
        displayName: "PRISM EQ",
        subtitle: "Parametric EQ · 24 bands, dynamic, mid/side, analyzer",
        kind: .audioEffect,
        category: .eq,
        searchTags: ["eq", "equalizer", "parametric", "parametric eq", "dynamic eq", "mid side", "analyzer",
                     "shelf", "low cut", "high cut", "filter", "notch", "tilt"],
        make: { PrismEQInstance() }
    )
}
