// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

// MARK: - DOWNSHIFT as a built-in audio effect
//
// Danger Audio's stock half-time effect (2026-11-06): GEAR 1.5× / 2× / 4×, LOOP ALL (the
// default: all the audio slowed, nothing left out) or 1/16 to 8 bars on the song's grid, SMOOTH with PERC / SUSTAIN / SWELL / FX crossfades, BAND split
// with BAND SOLO, MIX, and POWER with FADE IN / FADE OUT up to 16 bars. The face edits a
// `DownshiftPatch` (its parameter map: `DownshiftParam` in Engine/DownshiftDSP.swift), every
// edit goes to the DSP's mailbox, and the patch is the state saved with the project. Every
// control can be automated; automating POWER with long fades makes the transitions.

/// The face's model. Main thread.
final class DownshiftModel: ObservableObject {
    @Published private(set) var patch = DownshiftPatch()
    var publish: ((DownshiftPatch) -> Void)?
    var report: ((String, String) -> Void)?
    var onEdit: ((DownshiftPatch, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    private(set) var inGesture = false
    private var gestureLabel = "DOWNSHIFT"

    func update(label: String = "DOWNSHIFT", _ body: (inout DownshiftPatch) -> Void) {
        var p = patch
        body(&p)
        p.sanitize()
        guard p != patch else { return }
        let old = patch
        patch = p
        publish?(patch)
        if inGesture { gestureLabel = label }
        onEdit?(patch, inGesture ? .changed : .discrete, label, DownshiftParam.changes(from: old, to: p))
    }

    /// A knob turn or slider drag starts: everything until `endGesture` is one undo step.
    func beginGesture() {
        guard !inGesture else { return }
        inGesture = true
        gestureLabel = "DOWNSHIFT"
        onEdit?(patch, .began, gestureLabel, [])
    }

    func endGesture() {
        guard inGesture else { return }
        inGesture = false
        onEdit?(patch, .ended, gestureLabel, [])
    }

    /// Changes one control and shows it in the control bar.
    func set(_ name: String, _ body: (inout DownshiftPatch) -> Void) {
        update(label: "Downshift \(name.lowercased())", body)
        report?(name, Self.readout(name, patch))
    }

    func replace(_ p: DownshiftPatch) {
        var p = p
        p.sanitize()
        patch = p
        publish?(patch)
    }

    static func readout(_ name: String, _ p: DownshiftPatch) -> String {
        switch name {
        case "POWER": return p.power ? "ON" : "OFF"
        case "GEAR": return DownshiftMath.gears[p.gear].name
        case "LOOP": return DownshiftMath.loops[p.loop].name
        case "SMOOTH": return "\(p.smoothMode.label) · \(DownshiftMath.smoothText(p.smoothMs))"
        case "MODE": return p.smoothMode.label
        case "BAND LOW": return DownshiftMath.lowText(p.bandLow)
        case "BAND HIGH": return DownshiftMath.highText(p.bandHigh)
        case "BAND SOLO": return p.bandSolo ? "ON" : "OFF"
        case "MIX": return String(format: "%.0f %%", p.mix)
        case "FADE IN": return DownshiftMath.fades[p.fadeIn].name
        case "FADE OUT": return DownshiftMath.fades[p.fadeOut].name
        default: return ""
        }
    }
}

final class DownshiftInstance: StockInstance, StockProjectState {
    let model = DownshiftModel()
    /// The open face's live input.
    let faceTap = KitFaceTap()
    lazy var processor = DownshiftProcessor(faceTap: faceTap)
    private let readout = StockReadoutCoalescer()
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }
    var stateEdited: ((Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    private var synced: Data?
    private var historyTimer: Timer?

    init() {
        let mailbox = processor.mailbox, readout = self.readout
        model.publish = { mailbox.publish($0) }
        model.report = { name, value in readout.report(name, value) }
        model.onEdit = { [weak self] patch, phase, label, changes in
            guard let self, let data = DownshiftStock.encode(patch) else { return }
            self.synced = data
            self.stateEdited?(data, phase, label, changes)
        }
        mailbox.publish(model.patch)
        // Twice a second: grow the history when the song's tempo or time signature needs it, so
        // 8-bar loops play whole at any tempo, and while LOOP ALL's slowed playback falls behind.
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.processor.ensureHistory(tempo: ModuleClock.tempo, beatsPerBar: ModuleClock.host?.beatsPerBar ?? 4)
        }
        RunLoop.main.add(t, forMode: .common)
        historyTimer = t
    }

    deinit { historyTimer?.invalidate() }

    func projectStateChanged(_ data: Data?) {
        guard data != synced else { return }
        synced = data
        model.replace(DownshiftStock.patch(from: data))
    }

    func automatedParameters(_ ids: Set<ParameterID>) {
        processor.mailbox.setAutomated(ids)
    }

    var audioProcessor: AudioProcessor? { processor }
    var instrument: StockInstrument? { nil }

    func stateData() -> Data? { DownshiftStock.encode(model.patch) }

    func restore(_ data: Data) {
        guard let p = try? JSONDecoder().decode(DownshiftPatch.self, from: data) else { return }
        synced = data
        model.replace(p)
    }

    /// The approved face, drawn by its approved code (UI/PluginWebFace.swift).
    @MainActor func makeFace() -> AnyView {
        AnyView(PluginWebFace(DownshiftStock.descriptor.displayName) { DownshiftFaceSource(self) })
    }
}

enum DownshiftStock {
    static let descriptor = StockDescriptor(
        typeID: DownshiftProcessor.stockTypeID,
        displayName: "DOWNSHIFT",
        subtitle: "Half-time · all audio at half speed, 1.5× / 2× / 4×, tempo-synced loops, band split",
        kind: .audioEffect,
        category: .pitch,
        searchTags: ["half time", "halftime", "half-time", "half speed", "slow down", "slowdown", "octave down",
                     "slowed", "half speed all audio", "tape", "varispeed", "loop", "stutter", "beat drop", "transition", "chop", "quarter speed", "triplet"],
        make: { DownshiftInstance() },
        automation: StockAutomation(
            specs: { _ in DownshiftParam.specs },
            spec: { DownshiftParam.spec($0) },
            value: { id, data in DownshiftParam.index(of: id).map { DownshiftParam.value($0, in: DownshiftStock.patch(from: data)) } }
        )
    )

    static func encode(_ patch: DownshiftPatch) -> Data? { patch.encoded() }

    static func patch(from data: Data?) -> DownshiftPatch { DownshiftPatch.decoded(data) }
}
