// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Device hot-plug rules (pure: no AVFoundation, checked on Linux by tools/devices/check.sh)
//
// Any class-compliant USB-C device (interfaces, mics, instruments with audio, headphones and
// dongles, certified or not) can come or go at any moment. iOS then posts a route change, an
// engine configuration change and sometimes a media services reset, often several in a burst,
// and an uncertified dongle can report 0 Hz or 0 channels for a moment while it settles.
//
// AudioEngine never edits its graph inside those notifications. It asks DeviceChangeGate for one
// pass, waits `settleSeconds`, stops the device, then applies what these rules decide:
//   - the fixed project rate is independent of the negotiated device rates, which must be usable,
//   - the output channel count clamped to what the device has now,
//   - the input sink kept, made, made again for a new format, or removed while there is no input,
// and starts the device again. A pass that fails is retried with growing waits.

enum DeviceRoute {
    /// The wait after the first notification of a burst before the graph is touched.
    static let settleSeconds = 0.12

    /// Rates any class-compliant device may run (8 kHz phone dongles to 768 kHz DACs).
    static func usableRate(_ reported: Double) -> Double? {
        guard reported.isFinite, reported >= 8000, reported <= 768_000 else { return nil }
        return reported
    }

    /// Delay of the causal live input SRC (Native/LiveInputRate.cpp). Equal rates bypass it.
    static func inputConversionDelay(inputRate: Double, projectRate: Double) -> Double {
        guard let input = usableRate(inputRate), let project = usableRate(projectRate), abs(input - project) > 0.0001 else { return 0 }
        let taps = min(1024, max(48, 2 * Int(ceil(24 * max(1, input / project)))))
        return Double(taps - 1) / (2 * input)
    }

    /// Output channels the source node renders: the interface's channels when the metronome's
    /// pair or the immersive speakers need them, else 1-2. Never more than the device has now.
    static func outputChannels(hardware: Int, clickPair: Int, immersiveWanted: Int) -> Int {
        let hw = max(2, hardware)
        let click = (clickPair > 0 && hw >= (clickPair + 1) * 2) ? hw : 2
        let speakers = (immersiveWanted > 2 && hw > 2) ? hw : 2
        return max(click, speakers)
    }

    /// The mix → output connection may carry the multichannel format only while the device has
    /// at least that many outputs; otherwise the output node picks the device's own format.
    static func multichannelMixAllowed(outputChannels: Int, hardwareChannels: Int) -> Bool {
        outputChannels > 2 && hardwareChannels >= outputChannels
    }

    enum SinkStep: Equatable { case keep, install, reinstall, remove }

    /// What happens to the input sink after a device change.
    static func sinkStep(inputEnabled: Bool, hasSink: Bool, sinkChannels: Int, sinkRate: Double,
                         inputChannels: Int, inputRate: Double) -> SinkStep {
        let inputUsable = inputChannels > 0 && usableRate(inputRate) != nil
        guard inputEnabled, inputUsable else { return hasSink ? .remove : .keep }
        guard hasSink else { return .install }
        if inputChannels != sinkChannels || abs(inputRate - sinkRate) > 0.5 { return .reinstall }
        return .keep
    }

    /// True when the input is on but the device has no usable input yet (a dongle still
    /// settling): the pass is tried again so the input comes back by itself.
    static func inputMissing(inputEnabled: Bool, inputChannels: Int, inputRate: Double) -> Bool {
        inputEnabled && (inputChannels <= 0 || usableRate(inputRate) == nil)
    }

    /// Play, Record, the display clock's watchdog and the foreground may start a stopped device
    /// themselves only when nothing is switching and the graph already fits the device; anything
    /// else goes to a scheduled pass (the graph is only ever edited there).
    static func mayStartOutsidePass(passScheduled: Bool, passRunning: Bool, mediaResetPending: Bool,
                                    graphEditNeeded: Bool) -> Bool {
        !passScheduled && !passRunning && !mediaResetPending && !graphEditNeeded
    }

    /// How the app's one audio session is set up, the same for every input and output so the
    /// song sounds the same on all of them. The category is play-and-record always, input on or
    /// off: switching category when the input turned on changed how iOS treated the speaker and
    /// Bluetooth mid-song.
    struct SessionPlan: Equatable {
        /// iOS's least-processing mode: no automatic gain, EQ or noise shaping on the iPad's own
        /// mic or a headset mic (USB interfaces get none anyway), none on the output either.
        let measurementMode: Bool
        /// Bluetooth's headset (call) profile. iOS prefers it over stereo for any headset with a
        /// mic, and it turns Bluetooth playback into mono, narrow-band call audio, so it opens only
        /// while the input is on and Settings › Audio › Bluetooth Headset Mic asks for it.
        let bluetoothCallProfile: Bool
    }

    /// The session for the input state and the two Settings choices that need iOS's help:
    /// Bluetooth Headset Mic, and the iPad Microphone set to a Stereo pattern (stereo capture
    /// from the built-in mics is iOS processing itself, so that choice keeps iOS's standard mode).
    static func sessionPlan(inputEnabled: Bool, headsetMic: Bool, builtInStereoMic: Bool) -> SessionPlan {
        SessionPlan(measurementMode: !(inputEnabled && builtInStereoMic),
                    bluetoothCallProfile: inputEnabled && headsetMic)
    }

    /// Waits before each retry of a pass that could not finish (device not ready, start failed).
    /// nil = give up until the next notification, Play or the display clock's watchdog.
    static func retryDelay(attempt: Int) -> Double? {
        let waits = [0.1, 0.25, 0.5, 1.0, 2.0, 4.0]
        return attempt >= 0 && attempt < waits.count ? waits[attempt] : nil
    }
}

/// Coalesces bursts of device notifications into single passes, and never lets a pass run
/// inside another one. Main thread only.
struct DeviceChangeGate {
    private(set) var scheduled = false
    private(set) var running = false
    private(set) var again = false

    /// A notification arrived. True = schedule a pass (none is waiting yet).
    mutating func request() -> Bool {
        if running { again = true; return false }
        if scheduled { return false }
        scheduled = true
        return true
    }

    /// The scheduled pass starts. False = one is already running (it will run again after).
    mutating func begin() -> Bool {
        scheduled = false
        if running { again = true; return false }
        running = true
        return true
    }

    /// The pass finished. True = something changed meanwhile: schedule one more pass.
    mutating func end() -> Bool {
        running = false
        guard again else { return false }
        again = false
        scheduled = true
        return true
    }
}
