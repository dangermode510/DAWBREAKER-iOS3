// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Input monitoring: the pure rules
//
// The input monitoring on audio tracks, with
// ultra-low-latency effects recording (2026-11-06):
//
//   I key (MonitorMode)   ON   = the track always plays its input (armed or not).
//                         AUTO = the track plays its input while it is record-armed (the default).
//                         OFF  = never (set from the track inspector's MONITOR row).
//   The input runs through the track's whole channel strip: trim, console, Audio FX inserts,
//   sends, fader, pan and its output, like a region would.
//
//   Feedback protection   The iPad's own speaker next to a microphone howls. While the output is
//                         the built-in speaker, monitoring is held (I keys turn grey) unless
//                         Settings › Audio › Monitor Through Speaker is on. Whatever the output, a
//                         monitored input sitting at full scale for 0.4 s (a howl) mutes
//                         monitoring at once and asks before it comes back.
//   Low Latency Mode      Heard inputs and played instruments use the live processing path.
//                         The I/O buffer always follows the user's explicit setting; no plug-in
//                         is removed for its delay.
//   Recording latency     Takes are moved earlier by the round trip iOS reports (input latency +
//                         output latency + two I/O buffers), plus an optional offset, so what you
//                         played against what you heard lands on the grid.
//
// Everything here is plain Swift (no AVFoundation), so tools/monitor/check.sh runs it on Linux.

enum InputMonitoring {
    /// True when an audio track should hear its input (before feedback protection).
    /// `mode` is the track's I setting, `armed` its R key, `frozen` a Freeze render in place.
    static func wantsInput(isAudio: Bool, mode: MonitorMode, armed: Bool, frozen: Bool, softwareMonitoring: Bool) -> Bool {
        guard isAudio, softwareMonitoring, !frozen else { return false }
        switch mode {
        case .on: return true
        case .auto: return armed
        case .off: return false
        }
    }

    /// What the I key shows.
    enum KeyState: Equatable {
        /// Not monitoring.
        case off
        /// I is ON: monitoring whatever the arm.
        case on
        /// AUTO and armed: monitoring because the track is record-enabled (a softer light).
        case auto
        /// Wants to monitor but feedback protection is holding it (speaker, or a howl).
        case held
    }

    static func keyState(isAudio: Bool, mode: MonitorMode, armed: Bool, frozen: Bool, softwareMonitoring: Bool, held: Bool) -> KeyState {
        guard wantsInput(isAudio: isAudio, mode: mode, armed: armed, frozen: frozen, softwareMonitoring: softwareMonitoring) else { return .off }
        if held { return .held }
        return mode == .on ? .on : .auto
    }

    /// The I key's tap: ON ↔ AUTO (OFF, set in the inspector, also goes to ON).
    static func toggled(_ mode: MonitorMode) -> MonitorMode { mode == .on ? .auto : .on }
}

/// A monitor-only splice after dropping old queued input. It starts at the last heard stereo
/// sample, advancing by one 32nd at a time to the real signal in 32 frames, even across small render partitions.
/// Nothing is inserted into the raw input, recording, or sidechain buffers.
struct MonitorSplice {
    private static let length = 32
    private var remaining = 0
    private var anchorL: Float = 0, anchorR: Float = 0
    var active: Bool { remaining > 0 }

    @inline(__always) mutating func begin(left: Float, right: Float) {
        anchorL = left; anchorR = right
        remaining = Self.length
    }

    @inline(__always) mutating func reset() { remaining = 0 }

    @inline(__always) mutating func blend(left: Float, right: Float) -> (Float, Float) {
        guard remaining > 0 else { return (left, right) }
        let weight = Float(Self.length - remaining + 1) / Float(Self.length)
        remaining -= 1
        if remaining == 0 { return (left, right) }
        return (anchorL + (left - anchorL) * weight, anchorR + (right - anchorR) * weight)
    }
}

// MARK: - Where the sound comes out (feedback protection)

enum MonitorRoute: Equatable {
    /// The iPad's own speaker (or receiver): right next to its microphones.
    case speaker
    /// Wired / USB headphones.
    case headphones
    /// Bluetooth: works, but adds a large delay (~150-250 ms) you will hear.
    case bluetooth
    /// AirPlay: seconds of delay, useless for monitoring.
    case airPlay
    /// An interface's outputs, line out, HDMI, car audio.
    case external
    /// No output at all.
    case none

    /// From AVAudioSession's output port types (their raw strings, so this runs without
    /// AVFoundation). The worst port decides: a speaker anywhere in the route is a speaker.
    static func classify(outputPortTypes types: [String]) -> MonitorRoute {
        guard !types.isEmpty else { return .none }
        let routes = types.map(one)
        for r in [MonitorRoute.speaker, .airPlay, .bluetooth, .headphones, .external] where routes.contains(r) { return r }
        return .external
    }

    private static func one(_ t: String) -> MonitorRoute {
        switch t {
        case "Speaker", "Receiver": return .speaker
        case "Headphones": return .headphones
        case "BluetoothA2DPOutput", "BluetoothHFP", "BluetoothLE": return .bluetooth
        case "AirPlay": return .airPlay
        default: return .external        // USBAudio, LineOut, HDMIOutput, CarAudio, virtual …
        }
    }

    /// Monitoring can howl here.
    var feedbackRisk: Bool { self == .speaker }

    /// A warning worth showing once when monitoring starts on this route (nil = none).
    var latencyWarning: String? {
        switch self {
        case .bluetooth: return "BLUETOOTH ADDS ABOUT 200 MS — USE WIRED HEADPHONES TO MONITOR"
        case .airPlay: return "AIRPLAY DELAYS BY SECONDS — MONITOR ON WIRED HEADPHONES"
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .speaker: return "iPad Speaker"
        case .headphones: return "Headphones"
        case .bluetooth: return "Bluetooth"
        case .airPlay: return "AirPlay"
        case .external: return "External Output"
        case .none: return "No Output"
        }
    }
}

/// Why monitoring is held (nil = it isn't).
enum MonitorHold: Equatable {
    /// The output is the iPad speaker and Monitor Through Speaker is off.
    case speaker
    /// The feedback detector heard a howl; monitoring stays muted until the user lets it back.
    case feedback

    var message: String {
        switch self {
        case .speaker: return "MONITORING HELD ON THE IPAD SPEAKER — PLUG IN HEADPHONES (OR SETTINGS › AUDIO › MONITOR THROUGH SPEAKER)"
        case .feedback: return "FEEDBACK DETECTED — INPUT MONITORING MUTED"
        }
    }

    static func current(route: MonitorRoute, throughSpeaker: Bool, feedbackMuted: Bool) -> MonitorHold? {
        if feedbackMuted { return .feedback }
        if route.feedbackRisk && !throughSpeaker { return .speaker }
        return nil
    }
}

/// The howl detector the audio thread runs over the monitored input: the block's peak at or
/// above the threshold (-1 dBFS) for `holdSeconds` in a row trips it. A sung note, a hit or a
/// strum never sits pinned at full scale for that long; a feedback howl does within moments.
struct FeedbackDetector {
    var threshold: Float = 0.891          // -1 dBFS
    var holdSeconds: Double = 0.4
    private(set) var hotFrames = 0

    /// Audio thread. Returns true when it trips (once; call `reset` to arm it again).
    @inline(__always) mutating func feed(peak: Float, frames: Int, sampleRate: Double) -> Bool {
        if peak >= threshold { hotFrames += frames } else { hotFrames = 0 }
        if Double(hotFrames) >= holdSeconds * max(sampleRate, 1) {
            hotFrames = 0
            return true
        }
        return false
    }

    mutating func reset() { hotFrames = 0 }
}

// MARK: - Low Latency Mode

/// The requested I/O size is a device preference, not a track/monitoring choice.
/// iOS may negotiate another actual size, which the engine reports separately.
enum IOBufferPreference {
    static let choices = [32, 64, 128, 256, 512, 1024]
    static let defaultFrames = 128

    static func frames(saved: Int) -> Int { choices.contains(saved) ? saved : defaultFrames }

    static func duration(frames: Int, hardwareRate: Double) -> Double {
        Double(frames) / (hardwareRate.isFinite && hardwareRate > 0 ? hardwareRate : 48_000)
    }

    /// Report negotiated hardware frames in the same domain as the user's request.
    /// The engine's internal project-rate frame counts remain separate.
    static func negotiatedFrames(duration: Double, hardwareRate: Double, projectRate: Double) -> Int {
        let rate = hardwareRate.isFinite && hardwareRate > 0 ? hardwareRate : projectRate
        let frames = duration * rate
        guard frames.isFinite, frames >= 0, frames < Double(Int.max) else { return 0 }
        return Int(frames.rounded())
    }
}

enum LowLatency {
    /// Low Latency Mode affects the live processing paths, not the device buffer.
    /// Played MIDI and heard audio input get the appropriate live path; no plug-in
    /// is taken out for its delay.
    static func livePaths(audioMonitoring: Bool, liveMIDI: Bool, lowLatencyMode: Bool) -> (audio: Bool, midi: Bool) {
        (audioMonitoring && lowLatencyMode, liveMIDI && lowLatencyMode)
    }

    /// The keyboard's destination also plays live when it is not record armed. A track taking
    /// Internal MIDI In sends the key to its chain's root; both paths must stay live.
    static func liveMIDIIndices(target: UUID?, ids: [UUID], isMIDI: [Bool], roots: [Int]) -> Set<Int> {
        guard let target, let i = ids.firstIndex(of: target), i < isMIDI.count, isMIDI[i],
              i < roots.count, roots[i] >= 0, roots[i] < ids.count else { return [] }
        return [i, roots[i]]
    }

    /// The channels a monitored input passes through. Channels are numbered like
    /// `Project.signalRouting()`: tracks 0..<trackCount, then auxes. `targets[i]` is where channel i
    /// plays (-1 master, -2 nowhere, else a channel); `sends[i]` lists the aux numbers (0-based,
    /// so channel trackCount + k) channel i sends to with a level above zero. Returns the
    /// channels reached (the monitored ones included) and whether the master is.
    static func monitoredPath(monitored: [Int], targets: [Int], sends: [[Int]], trackCount: Int) -> (channels: Set<Int>, master: Bool) {
        var seen = Set<Int>()
        var master = false
        var stack = monitored.filter { $0 >= 0 && $0 < targets.count }
        while let c = stack.popLast() {
            guard seen.insert(c).inserted else { continue }
            let t = targets[c]
            if t == -1 { master = true } else if t >= 0 && t < targets.count { stack.append(t) }
            if c < sends.count {
                for k in sends[c] {
                    let ch = trackCount + k
                    if ch >= 0 && ch < targets.count { stack.append(ch) }
                }
            }
        }
        return (seen, master)
    }
}

// MARK: - Recording latency compensation

enum RecordLatency {
    /// Frames a take is moved earlier: what you play against what you hear reaches the engine
    /// after the output's way out (output latency + one buffer) and the input's way in (input
    /// latency + one buffer). `offsetMilliseconds` adds to it (positive = takes land earlier).
    static func frames(inputLatency: Double, outputLatency: Double, ioBuffer: Double, sampleRate: Double,
                       offsetMilliseconds: Double = 0) -> Int64 {
        let seconds = max(0, inputLatency) + max(0, outputLatency) + 2 * max(0, ioBuffer) + offsetMilliseconds / 1000
        return max(0, Int64((seconds * sampleRate).rounded()))
    }

    /// A key played against the audible mix enters through CoreMIDI, not the microphone.
    /// Move its recorded event back by the output path only. MIDI's buffer-quantization
    /// jitter is below one block; adding the microphone's input latency would overcorrect.
    static func midiFrames(outputLatency: Double, ioBuffer: Double, sampleRate: Double,
                           offsetMilliseconds: Double = 0) -> Int64 {
        let seconds = max(0, outputLatency) + max(0, ioBuffer) + offsetMilliseconds / 1000
        guard seconds.isFinite, sampleRate.isFinite, sampleRate > 0 else { return 0 }
        return max(0, Int64((seconds * sampleRate).rounded()))
    }

    /// The round trip in milliseconds (what Settings shows as the monitoring delay).
    static func roundTripMilliseconds(inputLatency: Double, outputLatency: Double, ioBuffer: Double) -> Double {
        (max(0, inputLatency) + max(0, outputLatency) + 2 * max(0, ioBuffer)) * 1000
    }
}
