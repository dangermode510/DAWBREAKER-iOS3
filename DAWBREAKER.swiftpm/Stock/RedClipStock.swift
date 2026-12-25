// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI
import Combine

// The imported Red Clip face uses packed sRGB colors from its standalone theme.
extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

// MARK: - Red Clip as a built-in audio effect
//
// The same ClipDSP and SharedState the Red Clip app and its AUv3 use, driven from a rack
// slot. The face (FaceplateView + help bubbles + preset menu) opens in the plug-in window
// exactly as it does in a DAW hosting the AUv3. POWER off passes audio through untouched.

final class RedClipInstance: StockInstance, StockProjectState {
    let face: FaceModel
    let processor: RedClipProcessor
    private let readout = StockReadoutCoalescer()
    /// Learn MIDI: the control moved by hand (Stock/StockHostControl.swift).
    let touches = StockTouchCoalescer()
    /// Native face edits now use the project-owned transaction, just like the other native FX.
    var stateEdited: ((Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    private var synced: Data?
    private var faceGesture = false
    var parameterReadout: ((String, String) -> Void)? {
        get { readout.output }
        set { readout.output = newValue }
    }

    @MainActor init() {
        face = FaceModel(isPlugin: true)
        processor = RedClipProcessor(face: face)
        let readout = self.readout
        let touches = self.touches
        face.params.onChange = { [weak self] p, v in
            readout.report(RedClipStock.name(p), RedClipStock.text(p, v))
            let id = ParameterID("redclip.\(p.rawValue)")
            touches.report(id)       // Learn MIDI
            self?.publishFaceEdit(label: "RED CLIP · " + RedClipStock.name(p), changes: [(id, Double(v))])
        }
    }

    var audioProcessor: AudioProcessor? { processor }
    var instrument: StockInstrument? { nil }

    func stateData() -> Data? {
        MainActor.assumeIsolated {
            let values = face.params.values
            var dict: [String: Any] = ["params": values, "power": face.shared.power.value != 0]
            dict["version"] = 1
            return try? PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        }
    }

    func restore(_ data: Data) {
        guard let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
        MainActor.assumeIsolated {
            if let values = dict["params"] as? [Float] { face.params.restore(values) }
            else if let values = dict["params"] as? [Double] { face.params.restore(values.map { Float($0) }) }
            if let power = dict["power"] as? Bool { face.setPowered(power) }
            synced = data
        }
    }

    @MainActor private func publishFaceEdit(label: String, changes: [(ParameterID, Double)]) {
        guard let data = stateData(), data != synced else { return }
        synced = data
        stateEdited?(data, faceGesture ? .changed : .discrete, label, changes)
    }

    @MainActor func beginFaceGesture() {
        guard !faceGesture, let data = stateData() else { return }
        faceGesture = true
        synced = data
        stateEdited?(data, .began, "RED CLIP", [])
    }

    @MainActor func endFaceGesture() {
        guard faceGesture else { return }
        faceGesture = false
        if let data = stateData() {
            synced = data
            stateEdited?(data, .ended, "RED CLIP", [])
        }
    }

    @MainActor func resetNativeFace() {
        beginFaceGesture()
        face.params.restore(Param.allCases.map(\.defaultValue))
        publishFaceEdit(label: "Reset RED CLIP", changes: [])
        endFaceGesture()
    }

    func projectStateChanged(_ data: Data?) {
        guard data != synced else { return }
        if let data { restore(data) }
        else {
            MainActor.assumeIsolated {
                face.params.restore(Param.allCases.map(\.defaultValue))
                face.setPowered(true)
                synced = nil
            }
        }
    }

    // The existing host parameter map and its live shared-memory automation remain unchanged.
    func automatedParameters(_ ids: Set<ParameterID>) {}

    /// Native graph in the rack; the separate 500-series Red Clip panel keeps its own art.
    @MainActor func makeFace() -> AnyView {
        AnyView(NativeRedClipFace(instance: self))
    }
}

/// The DAW-side processor: owns the DSP, reads the shared parameter memory the face writes.
final class RedClipProcessor: AudioProcessor {
    /// The open face's live input (UI/PluginWebFace.swift).
    let faceTap = KitFaceTap()
    let typeID = RedClipStock.descriptor.typeID
    private let shared: SharedState
    private var dsp: ClipDSP?
    private var peakL: Float = 0, peakR: Float = 0

    @MainActor init(face: FaceModel) {
        shared = face.shared
    }

    /// Red Clip's oversampling adds latency the DAW compensates (0 / 4 / 5 frames at 1x / 2x / 4x).
    var latencySamples: Int { ClipDSP.latencyFrames(oversampling: Float(oversampling)) }

    /// While playing: the OVERSAMPLING switch (1x / 2x / 4x = 0 / 1 / 2). A bounce, freeze or
    /// export (`RenderContext.offline`) always renders at 4x, the cleanest clipping, since there
    /// is no deadline to meet; the switch itself is left as set.
    private var oversampling: Int {
        RenderContext.offline ? RedClipProcessor.offlineOversampling : Int(shared[.oversampling].rounded())
    }
    static let offlineOversampling = 2

    func prepare(sampleRate: Double, maximumFrames: Int) {
        faceTap.sampleRate = sampleRate
        dsp = ClipDSP(sampleRate: sampleRate, shared: shared)
        dsp?.songTime = -1
        dsp?.timelineFrame = -1
    }

    func reset() {}

    /// Parameters come through Red Clip's own map (its face and presets write `shared`);
    /// the DAW's generic path mirrors into it by raw index.
    func setParameter(_ id: ParameterID, value: Double) {
        guard id.rawValue.hasPrefix("redclip."), let index = Int(id.rawValue.dropFirst("redclip.".count)),
              let p = Param(rawValue: index) else { return }
        shared[p] = min(max(Float(value), p.range.lowerBound), p.range.upperBound)
    }

    func process(_ block: StereoBlock) {
        faceTap.writeInput(block)
        guard let dsp, shared.power.value != 0 else { return }   // POWER off: dry passes untouched
        dsp.oversamplingOverride = RenderContext.offline ? RedClipProcessor.offlineOversampling : -1
        let l = block.left, r = block.right
        dsp.process(inL: UnsafePointer(l), inR: UnsafePointer(r), outL: l, outR: r, frames: block.frames, gliding: 0)
        var pl = peakL, pr = peakR
        for i in 0..<block.frames {
            let a = abs(l[i]), b = abs(r[i])
            if a > pl { pl = a }
            if b > pr { pr = b }
        }
        peakL = pl; peakR = pr
    }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL
        slot.peakRight = peakR
        slot.gainReductionDecibels = shared.meters[Meter.reductionDB.rawValue]
        peakL = 0; peakR = 0
    }
}

enum RedClipStock {
    static let descriptor = StockDescriptor(
        typeID: "danger.redclip",
        displayName: "RED CLIP",
        subtitle: "Clipper · Gold Clip style",
        kind: .audioEffect,
        category: .distortion,
        searchTags: ["clip", "clipper", "gold", "loud", "limiter", "saturation", "red"],
        make: { MainActor.assumeIsolated { RedClipInstance() } }
    )

    /// The control's name on the panel, for the control bar's readout.
    static func name(_ p: Param) -> String {
        switch p {
        case .inputDB: return "INPUT"
        case .driveDB: return "DRIVE"
        case .ceilingDB: return "CEILING"
        case .mix: return "MIX"
        case .outputDB: return "OUTPUT"
        case .clipMode: return "CLIP MODE"
        case .oversampling: return "OVERSAMPLING"
        case .link: return "LINK"
        case .bypass: return "BYPASS"
        case .gold: return "GOLD"
        case .goldMode: return "GOLD MODE"
        case .unity: return "UNITY"
        case .alchemy: return "ALCHEMY"
        case .boxTone: return "BOX TONE"
        case .delta: return "DELTA"
        case .mixUnlink: return "MIXER UNLINK"
        case .dry: return "DRY"
        case .wet: return "WET"
        case .broil: return "BROIL"
        }
    }

    /// The control's value as the readout shows it.
    static func text(_ p: Param, _ v: Float) -> String {
        let i = Int(v.rounded())
        switch p {
        case .inputDB, .outputDB, .driveDB: return String(format: "%+.1f dB", v)
        case .ceilingDB: return String(format: "%.1f dB", v)
        case .mix, .gold, .alchemy, .dry, .wet, .broil: return String(format: "%.0f%%", v)
        case .clipMode: return ["HARD", "CLASSIC", "MODERN"][max(0, min(2, i))]
        case .oversampling: return ["1x", "2x", "4x"][max(0, min(2, i))]
        case .goldMode: return i == 0 ? "MODERN" : "CLASSIC"
        case .boxTone: return ["FLAT", "MODERN", "CLASSIC"][max(0, min(2, i))]
        case .link, .bypass, .unity, .delta, .mixUnlink: return v > 0.5 ? "ON" : "OFF"
        }
    }

    /// Red Clip's parameters on the DAW's map, so presets, A/B and MIDI learn can reach them.
    static let parameters: [ParameterSpec] = Param.allCases.map { p in
        let isSwitch = p.range.upperBound - p.range.lowerBound <= 2 && p.range.lowerBound == 0 && p.range.upperBound.rounded() == p.range.upperBound
        // The panel's names: INPUT, DRIVE, … and each switch position's own word (HARD, 2x, ON …).
        return ParameterSpec(id: ParameterID("redclip.\(p.rawValue)"), label: name(p),
                             minimum: Double(p.range.lowerBound), maximum: Double(p.range.upperBound),
                             defaultValue: Double(p.defaultValue), unit: isSwitch ? .steps : .none,
                             stepNames: isSwitch ? (0...Int(p.range.upperBound)).map { text(p, Float($0)) } : [],
                             smoothingSeconds: 0)
    }
}
