// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import UIKit

// MARK: - Audio devices (Settings › App › Audio › Devices)
//
//   Autoselect Audio Devices  on (auto-detect): the input follows what is plugged in, by
//                             `InputAutoPick` (Model/AudioTrackInput.swift): a USB mic or interface
//                             plugged in now, else the wired one in use, else the iPad Microphone;
//                             a Bluetooth mic only when nothing else is there. Output: iOS.
//                             off: the input picked in the list (or a track's Input menu) is kept,
//                             and asked for again whenever a device comes or goes.
//   Input / Output            what is in use now. iOS routes output itself; the output row opens
//                             the system route picker (AirPlay / Bluetooth / wired).
//   iPad Microphone           which built-in microphone and pattern (Front - Stereo, Back - Mono…),
//                             from what this iPad offers. Stereo follows the screen's orientation.
//   Input Gain                −30 … +30 dB, applied by the engine before monitoring and recording;
//                             the interface's own gain (where iOS lets apps set it) stays at full
//                             scale as the 0 dB reference.
// All of these act on the shared audio session and only on the main thread.

enum AudioDevices {
    struct MicOption: Identifiable, Equatable { let id: String; let label: String }

    static var session: AVAudioSession { AVAudioSession.sharedInstance() }

    /// Inputs iOS offers right now (needs the input to be on: the play-and-record session): the
    /// iPad Microphone, class-compliant USB mics and interfaces, wired and Bluetooth headsets.
    static func inputs() -> [InputPortInfo] {
        (session.availableInputs ?? []).map { InputPortInfo(uid: $0.uid, name: $0.portName, kind: kind(of: $0.portType)) }
    }

    private static func kind(of type: AVAudioSession.Port) -> InputPortKind {
        switch type {
        case .builtInMic: return .builtIn
        case .bluetoothHFP, .bluetoothLE, .bluetoothA2DP: return .bluetooth
        default: return .wired      // USB audio, line in, headset mic, Thunderbolt, AVB, car audio
        }
    }

    static var currentInputUID: String? { session.currentRoute.inputs.first?.uid }

    static var currentInputName: String {
        session.currentRoute.inputs.first?.portName ?? "Input off"
    }

    /// Channels of the input in use (1 = a mono mic; 0 = the input is off).
    static var inputChannels: Int { session.currentRoute.inputs.isEmpty ? 0 : max(0, session.inputNumberOfChannels) }

    /// Inputs seen at the last pass: what is new at the next one was just plugged in.
    private static var seenInputs: Set<String> = []

    static var currentOutputName: String {
        session.currentRoute.outputs.map(\.portName).joined(separator: " + ").nonEmpty ?? "None"
    }

    /// Stable route identity for a user-supplied Spaces headphone measurement.
    static var currentOutputUID: String? { session.currentRoute.outputs.first?.uid }

    /// Hardware output channels (2 on the iPad's speaker, more on a multi-channel interface).
    static var outputChannels: Int { max(2, session.outputNumberOfChannels) }

    /// Applies Autoselect (auto-detect) or the picked input; called at start, from Settings, from a
    /// track's Input menu and on every route change (a device plugged in or pulled out). Main thread.
    static func applyInput(autoselect: Bool, uid: String) {
        let ports = inputs()
        let arrived = Set(ports.map(\.uid)).subtracting(seenInputs)
        seenInputs = Set(ports.map(\.uid))
        let wanted: String?
        if autoselect || uid.isEmpty {
            wanted = InputAutoPick.choose(ports, arrived: arrived, current: currentInputUID)
        } else {
            wanted = uid
        }
        // Asked only when it isn't already the input: asking again posts another route change.
        guard let wanted, currentInputUID != wanted,
              let port = session.availableInputs?.first(where: { $0.uid == wanted }) else { return }
        try? session.setPreferredInput(port)
    }

    private static var builtInMic: AVAudioSessionPortDescription? {
        session.availableInputs?.first { $0.portType == .builtInMic }
    }

    /// Front - Stereo, Front - Mono, Back - Stereo, Bottom - Mono … (what this iPad has).
    static func microphoneOptions() -> [MicOption] {
        guard let mic = builtInMic, let sources = mic.dataSources else { return [] }
        var out: [MicOption] = []
        for ds in sources {
            let place = ds.orientation?.rawValue ?? ds.dataSourceName
            let patterns = ds.supportedPolarPatterns ?? []
            if patterns.contains(.stereo) {
                out.append(MicOption(id: "\(ds.dataSourceID)|\(AVAudioSession.PolarPattern.stereo.rawValue)", label: "\(place) - Stereo"))
            }
            let mono = patterns.first { $0 != .stereo }
            out.append(MicOption(id: "\(ds.dataSourceID)|\(mono?.rawValue ?? "")", label: "\(place) - Mono"))
        }
        return out
    }

    /// The option in use now, if it is one of `microphoneOptions()`.
    static func currentMicrophoneID() -> String? {
        guard let mic = builtInMic, let ds = mic.selectedDataSource ?? mic.preferredDataSource else { return nil }
        let pattern = ds.selectedPolarPattern ?? ds.preferredPolarPattern
        if pattern == .stereo { return "\(ds.dataSourceID)|\(AVAudioSession.PolarPattern.stereo.rawValue)" }
        return microphoneOptions().first { $0.id.hasPrefix("\(ds.dataSourceID)|") && !$0.id.hasSuffix("|" + AVAudioSession.PolarPattern.stereo.rawValue) }?.id
    }

    /// True when a saved microphone choice ("<data source>|<pattern>") is a Stereo one.
    static func isStereoPattern(_ id: String) -> Bool {
        id.hasSuffix("|" + AVAudioSession.PolarPattern.stereo.rawValue)
    }

    /// Picks the built-in microphone and pattern ("<data source>|<pattern>"). Main thread.
    @discardableResult
    static func applyMicrophone(_ id: String) -> Bool {
        guard !id.isEmpty, let mic = builtInMic, let sources = mic.dataSources else { return false }
        let parts = id.split(separator: "|", omittingEmptySubsequences: false)
        guard let first = parts.first, let dsID = Int(first),
              let ds = sources.first(where: { $0.dataSourceID.intValue == dsID }) else { return false }
        let patternRaw = parts.count > 1 ? String(parts[1]) : ""
        do {
            if !patternRaw.isEmpty { try ds.setPreferredPolarPattern(AVAudioSession.PolarPattern(rawValue: patternRaw)) }
            // Only the microphone's own choice: which input is used stays with Autoselect / the
            // Input row (an interface plugged in is not swapped for the built-in mic).
            try mic.setPreferredDataSource(ds)
            if patternRaw == AVAudioSession.PolarPattern.stereo.rawValue {
                try session.setPreferredInputOrientation(stereoOrientation())
            }
            return true
        } catch {
            return false
        }
    }

    private static func stereoOrientation() -> AVAudioSession.StereoOrientation {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        switch scene?.interfaceOrientation {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        case .portrait: return .portrait
        default: return .landscapeRight
        }
    }

    /// True when the gain went to the interface itself; false means the engine applies it.
    @discardableResult
    static func applyInputGain(_ gain: Double) -> Bool {
        guard session.isInputGainSettable else { return false }
        do { try session.setInputGain(Float(min(max(gain, 0), 1))); return true } catch { return false }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
