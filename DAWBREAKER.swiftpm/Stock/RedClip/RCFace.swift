// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from RedClip. Renamed types: see Stock/RedClip/PORT_NOTES.md.
import SwiftUI

/// Everything the faceplate needs, shared by the app and the AUv3 plug-in.
@MainActor
final class FaceModel: ObservableObject {
    let shared: SharedState
    let params: RCParamStore
    let meters: MeterReader
    let isPlugin: Bool

    @Published private(set) var isPowered = true
    /// Which finish the faceplate shows: RedClip_Standard (red, the default) or RedClip_Platinum. Remembered between launches.
    private static let faceKey = "RedClip.Faceplate"
    @Published var faceplate: Faceplate = Faceplate(rawValue: UserDefaults.standard.string(forKey: FaceModel.faceKey) ?? "") ?? .face1 {
        didSet { UserDefaults.standard.set(faceplate.rawValue, forKey: Self.faceKey) }
    }
    var theme: PlateTheme { faceplate == .face1Platinum ? .platinum : .red }

    /// The screen's dB zoom tier (MeterZoom.swift). Remembered between launches.
    private static let zoomKey = "RedClip.MeterZoom"
    @Published var meterZoom: MeterZoom = MeterZoom(rawValue: UserDefaults.standard.integer(forKey: FaceModel.zoomKey)) ?? .full {
        didSet { UserDefaults.standard.set(meterZoom.rawValue, forKey: Self.zoomKey) }
    }

    func stepMeterZoom() { meterZoom = meterZoom.next }

    /// Which waveform layers show (the legend chips). Remembered between launches; all on at first.
    private static let layersKey = "RedClip.WaveLayers"
    @Published var waveLayers: WaveLayers = WaveLayers(rawValue: UserDefaults.standard.object(forKey: FaceModel.layersKey) as? Int ?? WaveLayers.all.rawValue) {
        didSet { UserDefaults.standard.set(waveLayers.rawValue, forKey: Self.layersKey) }
    }

    func toggleLayer(_ l: WaveLayers) {
        if waveLayers.contains(l) { waveLayers.remove(l) } else { waveLayers.insert(l) }
    }

    /// The app stops / starts its audio engine here; the plug-in just passes audio through.
    var onPowerChange: ((Bool) -> Void)?

    init(isPlugin: Bool) {
        let state = SharedState()
        shared = state
        params = RCParamStore(shared: state)
        meters = MeterReader(shared: state)
        self.isPlugin = isPlugin
    }

    func setPowered(_ on: Bool) {
        guard on != isPowered else { return }
        isPowered = on
        shared.power.value = on ? 1 : 0
        onPowerChange?(on)
    }

    func togglePower() { setPowered(!isPowered) }
}

// MARK: - Names and units for the host (hosts show these in automation lanes)

extension Param {
    /// Stable identifier, used for saved projects. Never rename these.
    var id: String { String(describing: self) }

    var title: String {
        switch self {
        case .inputDB: return "Input"
        case .driveDB: return "Drive"
        case .ceilingDB: return "Ceiling"
        case .mix: return "Mix"
        case .outputDB: return "Output"
        case .clipMode: return "Clip Mode"
        case .oversampling: return "Oversampling"
        case .link: return "Link"
        case .bypass: return "Bypass"
        case .gold: return "Red"
        case .goldMode: return "Red Mode"
        case .unity: return "Unity Gain"
        case .alchemy: return "Fire"
        case .boxTone: return "Box Tone"
        case .delta: return "Delta"
        case .mixUnlink: return "Unlink Dry/Wet"
        case .dry: return "Dry"
        case .wet: return "Wet"
        case .broil: return "Broil"
        }
    }

    /// Names for stepped controls, nil for continuous ones.
    var valueNames: [String]? {
        switch self {
        case .clipMode: return ["Hard", "Classic", "Modern"]
        case .oversampling: return ["1x", "2x", "4x"]
        case .goldMode: return ["Modern", "Classic"]
        case .boxTone: return ["Flat", "Modern", "Classic"]
        case .link, .bypass, .unity, .delta, .mixUnlink: return ["Off", "On"]
        default: return nil
        }
    }

    var isDecibels: Bool { self == .inputDB || self == .driveDB || self == .ceilingDB || self == .outputDB }
}
