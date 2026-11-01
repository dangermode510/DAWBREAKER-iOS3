// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import SwiftUI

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

final class RedClipInstance: StockInstance {
    let face: FaceModel
    let processor: RedClipProcessor

    @MainActor init() {
        face = FaceModel(isPlugin: true)
        processor = RedClipProcessor(face: face)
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
        }
    }

    @MainActor func makeFace() -> AnyView {
        // DAWBREAKER's own 500-series Red Clip panel (the app and its AUv3 keep their face).
        AnyView(RedClipPanelFace(face: face, params: face.params))
    }
}

/// The DAW-side processor: owns the DSP, reads the shared parameter memory the face writes.
final class RedClipProcessor: AudioProcessor {
    let typeID = RedClipStock.descriptor.typeID
    private let shared: SharedState
    private var dsp: ClipDSP?
    private var peakL: Float = 0, peakR: Float = 0

    @MainActor init(face: FaceModel) {
        shared = face.shared
    }

    /// Red Clip's oversampling adds latency the DAW compensates (0 / 4 / 5 frames at 1x / 2x / 4x).
    var latencySamples: Int { ClipDSP.latencyFrames(oversampling: shared[.oversampling]) }

    func prepare(sampleRate: Double, maximumFrames: Int) {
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
        guard let dsp, shared.power.value != 0 else { return }   // POWER off: dry passes untouched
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

    /// Red Clip's parameters on the DAW's map, so presets, A/B and MIDI learn can reach them.
    static let parameters: [ParameterSpec] = Param.allCases.map { p in
        let isSwitch = p.range.upperBound - p.range.lowerBound <= 2 && p.range.lowerBound == 0 && p.range.upperBound.rounded() == p.range.upperBound
        return ParameterSpec(id: ParameterID("redclip.\(p.rawValue)"), label: String(describing: p).uppercased(),
                             minimum: Double(p.range.lowerBound), maximum: Double(p.range.upperBound),
                             defaultValue: Double(p.defaultValue), unit: isSwitch ? .steps : .none,
                             stepNames: isSwitch ? (0...Int(p.range.upperBound)).map { "\($0)" } : [],
                             smoothingSeconds: 0)
    }
}

/// Red Clip's face in the plug-in window (what its AUv3 shows in a host).
struct RedClipFaceView: View {
    @ObservedObject var face: FaceModel
    private let tick = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    var body: some View {
        GeometryReader { geo in
            let layout = PlateLayout.current(face.faceplate)
            let size = CGSize(width: layout.size.width, height: layout.pluginHeight)
            let scale = min(geo.size.width / size.width, geo.size.height / size.height)
            FaceplateView(face: face, params: face.params, layout: layout)
                .helpBubbles(face, scale: layout.bubbleScale)
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
                .redClipPresetMenuHost(face: face)
        }
        .background(Color.black)
        .onReceive(tick) { _ in face.params.syncFromShared() }
    }
}
