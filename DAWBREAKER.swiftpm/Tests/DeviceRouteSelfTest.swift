// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: USB-C device hot-plug rules (Engine/DeviceRoute.swift), R DEVICES
//
// Pure: no engine. Also run on Linux by tools/devices/check.sh. Covers interfaces, USB mics,
// headphones and dongles (certified or not) coming and going, and the bursts of notifications
// iOS sends for each.

enum DeviceRouteSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Rates.
        let plain = DeviceRoute.sessionPlan(inputEnabled: true, headsetMic: false, builtInStereoMic: false)
        check(!plain.bluetoothCallProfile
              && !DeviceRoute.sessionPlan(inputEnabled: false, headsetMic: true, builtInStereoMic: false).bluetoothCallProfile,
              "R DEVICES: Bluetooth playback stays full stereo quality unless the headset mic is asked for")
        check(DeviceRoute.sessionPlan(inputEnabled: true, headsetMic: true, builtInStereoMic: false).bluetoothCallProfile,
              "R DEVICES: Bluetooth Headset Mic on opens the headset's mic")
        check(plain.measurementMode && DeviceRoute.sessionPlan(inputEnabled: false, headsetMic: false, builtInStereoMic: true).measurementMode
              && DeviceRoute.sessionPlan(inputEnabled: true, headsetMic: true, builtInStereoMic: false).measurementMode,
              "R DEVICES: every input and output runs without iOS's own processing (same sound everywhere)")
        check(!DeviceRoute.sessionPlan(inputEnabled: true, headsetMic: false, builtInStereoMic: true).measurementMode,
              "R DEVICES: the iPad Microphone's Stereo pattern keeps iOS's standard mode (stereo capture needs it)")
        check(DeviceRoute.usableRate(0) == nil && DeviceRoute.usableRate(.nan) == nil && DeviceRoute.usableRate(-48000) == nil,
              "R DEVICES: a dongle reporting 0 Hz (or nonsense) while it settles must not be used")
        check(DeviceRoute.usableRate(44100) == 44100 && DeviceRoute.usableRate(48000) == 48000 && DeviceRoute.usableRate(192_000) == 192_000,
              "R DEVICES: 44.1, 48 and 192 kHz interfaces must be used as reported")
        check(DeviceRoute.usableRate(8000) == 8000 && DeviceRoute.usableRate(768_000) == 768_000 && DeviceRoute.usableRate(1_000_000) == nil,
              "R DEVICES: 8 kHz headset dongles to 768 kHz DACs are usable, nothing beyond")

        check(DeviceRoute.inputConversionDelay(inputRate: 48000, projectRate: 48000) == 0,
              "R DEVICES: matching hardware/project clocks bypass input conversion")
        check(abs(DeviceRoute.inputConversionDelay(inputRate: 16000, projectRate: 48000) - 23.5/16000) < 1e-9,
              "R DEVICES: Bluetooth input SRC contributes its actual causal delay")
        check(abs(DeviceRoute.inputConversionDelay(inputRate: 96000, projectRate: 48000) - 47.5/96000) < 1e-9,
              "R DEVICES: downsample filter delay follows input time, not output frame label")

        // Outputs.
        check(DeviceRoute.outputChannels(hardware: 2, clickPair: 0, immersiveWanted: 2) == 2,
              "R DEVICES: stereo headphones and the iPad speaker render 2 channels")
        check(DeviceRoute.outputChannels(hardware: 8, clickPair: 1, immersiveWanted: 2) == 8,
              "R DEVICES: the click on Output 3-4 of an 8-out interface opens all 8")
        check(DeviceRoute.outputChannels(hardware: 2, clickPair: 1, immersiveWanted: 2) == 2,
              "R DEVICES: pulling the interface out (click on 3-4) must fall back to 1-2")
        check(DeviceRoute.outputChannels(hardware: 0, clickPair: 3, immersiveWanted: 8) == 2,
              "R DEVICES: a device reporting 0 outputs must still render 1-2, never 0")
        check(DeviceRoute.outputChannels(hardware: 6, clickPair: 0, immersiveWanted: 12) == 6,
              "R DEVICES: immersive speakers open what the interface has")
        check(DeviceRoute.outputChannels(hardware: 4, clickPair: 2, immersiveWanted: 2) == 2,
              "R DEVICES: a click pair the interface doesn't have stays on 1-2")
        check(DeviceRoute.multichannelMixAllowed(outputChannels: 8, hardwareChannels: 8)
              && !DeviceRoute.multichannelMixAllowed(outputChannels: 8, hardwareChannels: 2)
              && !DeviceRoute.multichannelMixAllowed(outputChannels: 2, hardwareChannels: 8),
              "R DEVICES: the multichannel mix format is used only while the device has those outputs")

        // Input sink.
        typealias S = DeviceRoute.SinkStep
        func sink(_ on: Bool, has: Bool, sc: Int = 2, sr: Double = 48000, ic: Int, ir: Double) -> S {
            DeviceRoute.sinkStep(inputEnabled: on, hasSink: has, sinkChannels: sc, sinkRate: sr, inputChannels: ic, inputRate: ir)
        }
        check(sink(true, has: true, ic: 2, ir: 48000) == .keep, "R DEVICES: the same input keeps its sink")
        check(sink(true, has: true, ic: 1, ir: 48000) == .reinstall, "R DEVICES: a mono USB mic replacing the stereo mic remakes the sink")
        check(sink(true, has: true, ic: 2, ir: 44100) == .reinstall, "R DEVICES: an interface at 44.1 kHz remakes the sink")
        check(sink(true, has: true, ic: 18, ir: 96000) == .reinstall, "R DEVICES: an 18-in interface remakes the sink")
        check(sink(true, has: true, ic: 0, ir: 48000) == .remove, "R DEVICES: an input with no channels (dongle settling) removes the sink")
        check(sink(true, has: true, ic: 2, ir: 0) == .remove, "R DEVICES: an input at 0 Hz removes the sink")
        check(sink(true, has: false, ic: 2, ir: 48000) == .install, "R DEVICES: an input that arrives later gets its sink")
        check(sink(true, has: false, ic: 0, ir: 0) == .keep, "R DEVICES: no input and no sink: nothing to do")
        check(sink(false, has: false, ic: 2, ir: 48000) == .keep, "R DEVICES: input off never makes a sink")
        check(sink(false, has: true, ic: 2, ir: 48000) == .remove, "R DEVICES: input off removes a sink left over")
        check(DeviceRoute.inputMissing(inputEnabled: true, inputChannels: 0, inputRate: 48000)
              && !DeviceRoute.inputMissing(inputEnabled: true, inputChannels: 1, inputRate: 48000)
              && !DeviceRoute.inputMissing(inputEnabled: false, inputChannels: 0, inputRate: 0),
              "R DEVICES: a missing input is retried only while the input is on")

        // Only a scheduled pass edits the graph.
        check(DeviceRoute.mayStartOutsidePass(passScheduled: false, passRunning: false, mediaResetPending: false, graphEditNeeded: false),
              "R DEVICES: Play may start a stopped device whose graph already fits")
        check(!DeviceRoute.mayStartOutsidePass(passScheduled: true, passRunning: false, mediaResetPending: false, graphEditNeeded: false)
              && !DeviceRoute.mayStartOutsidePass(passScheduled: false, passRunning: true, mediaResetPending: false, graphEditNeeded: false),
              "R DEVICES: nothing starts the device while a device change is waiting or running")
        check(!DeviceRoute.mayStartOutsidePass(passScheduled: false, passRunning: false, mediaResetPending: true, graphEditNeeded: false),
              "R DEVICES: after an iOS audio reset only the pass may start (it makes the new engine)")
        check(!DeviceRoute.mayStartOutsidePass(passScheduled: false, passRunning: false, mediaResetPending: false, graphEditNeeded: true),
              "R DEVICES: a new rate, outputs or input is never rewired from Play, the watchdog, the foreground or an interruption")

        // Retries.
        var waits: [Double] = []
        var n = 0
        while let w = DeviceRoute.retryDelay(attempt: n) { waits.append(w); n += 1; if n > 100 { break } }
        check(n > 0 && n <= 10, "R DEVICES: retries must stop after a few tries (got \(n))")
        check(zip(waits, waits.dropFirst()).allSatisfy { $0 < $1 }, "R DEVICES: retry waits must grow")
        check(waits.reduce(0, +) < 15, "R DEVICES: all retries must finish within 15 s")
        check(DeviceRoute.retryDelay(attempt: -1) == nil, "R DEVICES: a negative attempt is never retried")

        // Gate: a burst (route change + configuration change + another route change) is one pass.
        var g = DeviceChangeGate()
        var scheduled = 0
        for _ in 0..<5 { if g.request() { scheduled += 1 } }
        check(scheduled == 1, "R DEVICES: a burst of 5 notifications must schedule one pass (got \(scheduled))")
        check(g.begin(), "R DEVICES: the scheduled pass runs")
        check(!g.request() && !g.begin(), "R DEVICES: nothing runs inside a running pass (no graph edit inside another)")
        check(g.end(), "R DEVICES: a notification during a pass schedules one more pass after it")
        check(g.begin() && !g.end(), "R DEVICES: the follow-up pass runs once and ends quietly")
        check(g.request(), "R DEVICES: a later notification schedules a new pass")
        _ = g.begin()
        check(!g.end() && !g.running && !g.scheduled, "R DEVICES: a quiet pass leaves the gate idle")

        // A long hot-plug storm (plug, pull, plug... an uncertified dongle with a loose contact).
        var storm = DeviceChangeGate()
        var running = 0, maxRunning = 0, passes = 0
        for i in 0..<1000 {
            _ = storm.request()
            if i % 7 == 0, storm.scheduled, storm.begin() {
                running += 1; maxRunning = max(maxRunning, running); passes += 1
                _ = storm.request()
                running -= 1
                _ = storm.end()
            }
        }
        check(maxRunning == 1, "R DEVICES: never two passes at once in a plug / pull storm")
        check(passes > 0 && passes <= 1000 / 7 + 1, "R DEVICES: a storm runs at most one pass per settle (got \(passes))")
    }
}
