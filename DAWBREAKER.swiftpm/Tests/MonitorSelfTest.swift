// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: input monitoring's pure rules (Model/InputMonitoring.swift), R MONITOR
//
// Pure: no Session, no engine. Also run on Linux by tools/monitor/check.sh, with the input
// ring's backlog trim (Engine/AudioInput.swift › InputRing.trimBacklog). The session and engine
// checks (I keys, input on for an unarmed track, Low Latency bypass in the graph, the gate)
// are in MonitorSessionSelfTest.

enum MonitorSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Which tracks hear their input.
        func wants(_ mode: MonitorMode, audio: Bool = true, armed: Bool, frozen: Bool = false, sw: Bool = true) -> Bool {
            InputMonitoring.wantsInput(isAudio: audio, mode: mode, armed: armed, frozen: frozen, softwareMonitoring: sw)
        }
        check(wants(.on, armed: false), "R MONITOR: I on must monitor an audio track that is not armed")
        check(wants(.auto, armed: true) && !wants(.auto, armed: false), "R MONITOR: AUTO must monitor only while the track is armed")
        check(!wants(.off, armed: true) && !wants(.off, armed: false), "R MONITOR: OFF must never monitor")
        check(!wants(.on, audio: false, armed: true), "R MONITOR: only audio tracks monitor an input")
        check(!wants(.on, armed: true, frozen: true), "R MONITOR: a frozen track plays its render, never the input")
        check(!wants(.on, armed: true, sw: false), "R MONITOR: Software Monitoring off must stop all monitoring (direct monitoring on the interface)")

        // The I key.
        func key(_ mode: MonitorMode, armed: Bool, held: Bool = false) -> InputMonitoring.KeyState {
            InputMonitoring.keyState(isAudio: true, mode: mode, armed: armed, frozen: false, softwareMonitoring: true, held: held)
        }
        check(key(.on, armed: false) == .on && key(.auto, armed: true) == .auto && key(.auto, armed: false) == .off && key(.off, armed: true) == .off,
              "R MONITOR: the I key must show ON, AUTO-while-armed and off")
        check(key(.on, armed: false, held: true) == .held && key(.auto, armed: false, held: true) == .off,
              "R MONITOR: a held key shows only on a track that wants its input")
        check(InputMonitoring.toggled(.on) == .auto && InputMonitoring.toggled(.auto) == .on && InputMonitoring.toggled(.off) == .on,
              "R MONITOR: tapping I must go ON ↔ AUTO (OFF goes to ON)")

        // Where the sound comes out.
        check(MonitorRoute.classify(outputPortTypes: ["Speaker"]) == .speaker && MonitorRoute.classify(outputPortTypes: ["Receiver"]) == .speaker,
              "R MONITOR: the iPad speaker (and receiver) must count as the speaker")
        check(MonitorRoute.classify(outputPortTypes: ["Headphones"]) == .headphones, "R MONITOR: wired headphones must count as headphones")
        check(MonitorRoute.classify(outputPortTypes: ["USBAudio"]) == .external && MonitorRoute.classify(outputPortTypes: ["LineOut"]) == .external,
              "R MONITOR: an interface / line out must count as an external output")
        check(MonitorRoute.classify(outputPortTypes: ["BluetoothA2DPOutput"]) == .bluetooth && MonitorRoute.classify(outputPortTypes: ["AirPlay"]) == .airPlay,
              "R MONITOR: Bluetooth and AirPlay must be told apart (each warns about its delay)")
        check(MonitorRoute.classify(outputPortTypes: ["USBAudio", "Speaker"]) == .speaker, "R MONITOR: a speaker anywhere in the route decides")
        check(MonitorRoute.classify(outputPortTypes: []) == .none, "R MONITOR: no output is no route")
        check(MonitorRoute.speaker.feedbackRisk && !MonitorRoute.headphones.feedbackRisk && !MonitorRoute.external.feedbackRisk,
              "R MONITOR: only the speaker is a feedback risk")
        check(MonitorRoute.bluetooth.latencyWarning != nil && MonitorRoute.airPlay.latencyWarning != nil && MonitorRoute.headphones.latencyWarning == nil,
              "R MONITOR: Bluetooth and AirPlay must warn about their delay, headphones must not")

        // Feedback protection's hold.
        check(MonitorHold.current(route: .speaker, throughSpeaker: false, feedbackMuted: false) == .speaker,
              "R MONITOR: monitoring must be held on the iPad speaker")
        check(MonitorHold.current(route: .speaker, throughSpeaker: true, feedbackMuted: false) == nil,
              "R MONITOR: Monitor Through Speaker must let monitoring run on the speaker")
        check(MonitorHold.current(route: .headphones, throughSpeaker: false, feedbackMuted: false) == nil,
              "R MONITOR: headphones must never hold monitoring")
        check(MonitorHold.current(route: .headphones, throughSpeaker: false, feedbackMuted: true) == .feedback
              && MonitorHold.current(route: .speaker, throughSpeaker: true, feedbackMuted: true) == .feedback,
              "R MONITOR: after a howl monitoring stays muted whatever the route")

        // The howl detector.
        var d = FeedbackDetector()
        let rate = 48_000.0, block = 128
        var trippedAt = -1
        for b in 0..<400 where trippedAt < 0 { if d.feed(peak: 0.98, frames: block, sampleRate: rate) { trippedAt = b } }
        let trippedSeconds = Double((trippedAt + 1) * block) / rate
        check(trippedAt >= 0 && trippedSeconds >= 0.4 && trippedSeconds < 0.41,
              "R MONITOR: a howl pinned at full scale must trip the detector after 0.4 s (got \(trippedSeconds) s)")
        d.reset()
        var falseTrip = false
        for b in 0..<2000 {
            // A loud performance: peaks near full scale, but not in every block for 0.4 s.
            let peak: Float = (b % 40) < 30 ? 0.95 : 0.5
            if d.feed(peak: peak, frames: block, sampleRate: rate) { falseTrip = true }
        }
        check(!falseTrip, "R MONITOR: loud playing that drops below -1 dBFS now and then must never trip the detector")
        d.reset()
        var quietTrip = false
        for _ in 0..<2000 where d.feed(peak: 0.7, frames: block, sampleRate: rate) { quietTrip = true }
        check(!quietTrip, "R MONITOR: a steady signal below -1 dBFS must never trip the detector")

        // Device preference and low-latency routing are independent. In every route/arm/
        // selection state retain the explicit size (even 32 or 1024), and still use the
        // appropriate live audio/MIDI path when enabled.
        for frames in [32, 64, 128, 256, 512, 1024] {
            for rate in [44_100.0, 48_000, 96_000, 192_000] {
                for route in [MonitorRoute.speaker, .headphones, .bluetooth, .airPlay, .external, .none] {
                    for armed in [false, true] {
                        for selectedMIDI in [false, true] {
                            for low in [false, true] {
                                let held = MonitorHold.current(route: route, throughSpeaker: false, feedbackMuted: false) != nil
                                let heard = InputMonitoring.wantsInput(isAudio: true, mode: .auto, armed: armed, frozen: false, softwareMonitoring: true) && !held
                                let paths = LowLatency.livePaths(audioMonitoring: heard, liveMIDI: selectedMIDI, lowLatencyMode: low)
                                let preferred = IOBufferPreference.frames(saved: frames)
                                let requestedDuration = IOBufferPreference.duration(frames: preferred, hardwareRate: rate)
                                check(preferred == frames && abs(requestedDuration * rate - Double(frames)) < 1e-9
                                      && paths.audio == (heard && low) && paths.midi == (selectedMIDI && low),
                                      "R MONITOR: explicit I/O buffer does not follow route, arm, selected instrument or low-latency routing")
                            }
                        }
                    }
                }
            }
        }
        check(IOBufferPreference.frames(saved: 0) == 128 && IOBufferPreference.frames(saved: 1028) == 128
              && IOBufferPreference.duration(frames: 1024, hardwareRate: 0) == 1024.0 / 48_000,
              "R MONITOR: existing default and missing hardware-rate fallback are preserved")
        // The hardware may run at a different rate than the fixed project. The
        // negotiated buffer's UI value is the hardware frame count, not the
        // converted project-domain count passed to render-ahead.
        for frames in IOBufferPreference.choices {
            for hardwareRate in [44_100.0, 48_000, 96_000, 192_000] {
                for projectRate in [44_100.0, 48_000, 96_000] {
                    let duration = IOBufferPreference.duration(frames: frames, hardwareRate: hardwareRate)
                    check(IOBufferPreference.negotiatedFrames(duration: duration, hardwareRate: hardwareRate, projectRate: projectRate) == frames,
                          "R MONITOR: actual buffer is shown in negotiated hardware frames across project-rate conversion")
                }
            }
        }
        let usbDuration = IOBufferPreference.duration(frames: 1024, hardwareRate: 44_100)
        check(IOBufferPreference.negotiatedFrames(duration: usbDuration, hardwareRate: 44_100, projectRate: 48_000) == 1024
              && Int((usbDuration * 48_000).rounded()) == 1115
              && IOBufferPreference.negotiatedFrames(duration: usbDuration, hardwareRate: 0, projectRate: 48_000) == 1115,
              "R MONITOR: 44.1k hardware reports 1024, while 48k project processing remains 1115")
        let liveIDs = [UUID(), UUID(), UUID()]
        check(LowLatency.liveMIDIIndices(target: liveIDs[1], ids: liveIDs, isMIDI: [true, true, false], roots: [0, 0, 2]) == [0, 1],
              "R MONITOR: an unarmed selected MIDI receiver and its Internal MIDI root must both stay live")
        check(LowLatency.liveMIDIIndices(target: liveIDs[0], ids: liveIDs, isMIDI: [true, true, false], roots: [0, 0, 2]) == [0]
              && LowLatency.liveMIDIIndices(target: liveIDs[2], ids: liveIDs, isMIDI: [true, true, false], roots: [0, 0, 2]).isEmpty
              && LowLatency.liveMIDIIndices(target: UUID(), ids: liveIDs, isMIDI: [true, true, false], roots: [0, 0, 2]).isEmpty,
              "R MONITOR: only a selected MIDI track enters the live path")
        // Channels: tracks 0 1 2 (2 = a Summing Stack main), aux 3 (bus 0), aux 4 (bus 1).
        // 0 → stack 2 → master; 0 sends to bus 0 (aux 3) → aux 4 → master. 1 → master, sends to bus 1.
        let path = LowLatency.monitoredPath(monitored: [0], targets: [2, -1, -1, 4, -1], sends: [[0], [1], [], [], []], trackCount: 3)
        check(path.channels == [0, 2, 3, 4] && path.master,
              "R MONITOR: the monitored path must follow the output (a stack main), the sends, aux into aux, and reach the master (got \(path.channels.sorted()))")
        let nowhere = LowLatency.monitoredPath(monitored: [1], targets: [-1, -2], sends: [[], []], trackCount: 2)
        check(nowhere.channels == [1] && !nowhere.master, "R MONITOR: a track with no output must not pull the master into the path")
        check(LowLatency.monitoredPath(monitored: [], targets: [-1], sends: [[]], trackCount: 1).channels.isEmpty,
              "R MONITOR: nothing monitoring means nothing on the path")
        let looped = LowLatency.monitoredPath(monitored: [0], targets: [1, 0], sends: [[], []], trackCount: 2)
        check(looped.channels == [0, 1], "R MONITOR: a routing loop must not hang the path search")

        // Recording latency compensation.
        let f = RecordLatency.frames(inputLatency: 0.002, outputLatency: 0.003, ioBuffer: 128.0 / 48_000, sampleRate: 48_000)
        check(f == 96 + 144 + 256, "R MONITOR: takes must move earlier by input + output latency + two buffers (got \(f) frames)")
        check(RecordLatency.frames(inputLatency: 0.002, outputLatency: 0.003, ioBuffer: 0, sampleRate: 48_000, offsetMilliseconds: 1) == 288,
              "R MONITOR: the offset must add to the round trip")
        check(RecordLatency.frames(inputLatency: 0, outputLatency: 0, ioBuffer: 0, sampleRate: 48_000, offsetMilliseconds: -50) == 0,
              "R MONITOR: a take must never move later than where it was heard")
        check(abs(RecordLatency.roundTripMilliseconds(inputLatency: 0.002, outputLatency: 0.003, ioBuffer: 0.001) - 7) < 1e-9,
              "R MONITOR: the round trip shown in Settings must be in + out + two buffers")
        let midi = RecordLatency.midiFrames(outputLatency: 0.003, ioBuffer: 128.0 / 48_000, sampleRate: 48_000)
        check(midi == 144 + 128 && midi < f,
              "R MIDI RECORD LATENCY: keys use output latency and one buffer, never microphone input latency (got \(midi))")
        check(RecordLatency.midiFrames(outputLatency: 0.003, ioBuffer: 0, sampleRate: 48_000, offsetMilliseconds: 1) == 192
              && RecordLatency.midiFrames(outputLatency: 0, ioBuffer: 0, sampleRate: 48_000, offsetMilliseconds: -50) == 0,
              "R MIDI RECORD LATENCY: the user offset is applied and never moves a take forward")

        // The input ring never lags more than the kept backlog.
        let ring = InputRing(capacity: 4096)
        var ones = [Float](repeating: 1, count: 1000), twos = [Float](repeating: 2, count: 256)
        ones.withUnsafeBufferPointer { p in ring.push(p.baseAddress!, p.baseAddress!, count: 1000) }
        twos.withUnsafeBufferPointer { p in ring.push(p.baseAddress!, p.baseAddress!, count: 256) }
        let dropped = ring.trimBacklog(keeping: 256)
        var l = [Float](repeating: 0, count: 256), r = [Float](repeating: 0, count: 256)
        let got = l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in ring.pop(into: lp.baseAddress!, rp.baseAddress!, count: 256) } }
        check(dropped == 1000 && got == 256 && l.allSatisfy { $0 == 2 } && ring.available == 0,
              "R MONITOR: a backlog must be trimmed to the newest frames (dropped \(dropped), first \(l.first ?? -1))")
        check(ring.trimBacklog(keeping: 256) == 0, "R MONITOR: an input ring within the backlog must be left alone")
        // Both channels wrap at a different point from the destination block. The tail after
        // an underrun must be silent, even when that output buffer held a previous block.
        let wrap = InputRing(capacity: 8)
        let sequence: [Float] = [1, 2, 3, 4, 5, 6, 7]
        let other = sequence.map { -$0 }
        sequence.withUnsafeBufferPointer { a in other.withUnsafeBufferPointer { b in
            wrap.push(a.baseAddress!, b.baseAddress!, count: 7)
            _ = l.withUnsafeMutableBufferPointer { x in r.withUnsafeMutableBufferPointer { y in
                wrap.pop(into: x.baseAddress!, y.baseAddress!, count: 5)
            } }
            wrap.push(a.baseAddress!, b.baseAddress!, count: 7)
        } }
        let kept = l.withUnsafeMutableBufferPointer { x in r.withUnsafeMutableBufferPointer { y in
            wrap.pop(into: x.baseAddress!, y.baseAddress!, count: 6, keeping: 4)
        } }
        check(kept == 4 && Array(l.prefix(6)) == [2, 3, 4, 5, 0, 0] && Array(r.prefix(6)) == [-2, -3, -4, -5, 0, 0]
              && wrap.available == 0 && wrap.pushedTotal == 12, "R MONITOR: wrapped stereo copy, trim, overflow and underrun")
        // Prime only at a discontinuity: a partial block is not discarded while waiting.
        let prime = InputRing(capacity: 16)
        sequence.withUnsafeBufferPointer { p in prime.push(p.baseAddress!, p.baseAddress!, count: 4) }
        let early = l.withUnsafeMutableBufferPointer { x in r.withUnsafeMutableBufferPointer { y in
            prime.pop(into: x.baseAddress!, y.baseAddress!, count: 4, minimumReady: 8)
        } }
        check(early == 0 && prime.available == 4 && l.prefix(4).allSatisfy { $0 == 0 },
              "R MONITOR: a route primes silently without consuming the first input block")
        sequence.withUnsafeBufferPointer { p in prime.push(p.baseAddress!, p.baseAddress!, count: 4) }
        let ready = l.withUnsafeMutableBufferPointer { x in r.withUnsafeMutableBufferPointer { y in
            prime.pop(into: x.baseAddress!, y.baseAddress!, count: 4, minimumReady: 8)
        } }
        check(ready == 4 && prime.available == 4 && Array(l.prefix(4)) == [1,2,3,4],
              "R MONITOR: a primed input has one full block of real audio left, in order")
        // A full read can still jump when older input was trimmed. Preserve the real stereo
        // PCM for recording/sidechain use and tell monitoring exactly when that splice occurred.
        let backlog = InputRing(capacity: 128)
        let old = [Float](repeating: -1, count: 64)
        let new = [Float](repeating: 1, count: 64)
        old.withUnsafeBufferPointer { p in backlog.push(p.baseAddress!, p.baseAddress!, count: 63) }
        new.withUnsafeBufferPointer { p in backlog.push(p.baseAddress!, p.baseAddress!, count: 64) }
        let result = l.withUnsafeMutableBufferPointer { x in r.withUnsafeMutableBufferPointer { y in
            backlog.popWithStatus(into: x.baseAddress!, y.baseAddress!, count: 32, keeping: 64)
        } }
        check(result.frames == 32 && result.dropped == 63 && l.prefix(32).allSatisfy { $0 == 1 },
              "R MONITOR: a complete read must accurately flag the discarded input without altering raw samples")
        let noDrop = l.withUnsafeMutableBufferPointer { x in r.withUnsafeMutableBufferPointer { y in
            backlog.popWithStatus(into: x.baseAddress!, y.baseAddress!, count: 32)
        } }
        check(noDrop.frames == 32 && noDrop.dropped == 0 && backlog.available == 0,
              "R MONITOR: a recording read never asks to trim")

        let partitions = [1, 2, 7, 16, 31, 32, 64]
        for partition in partitions {
            var splice = MonitorSplice()
            splice.begin(left: -1, right: 0.5)
            var previous: Float = -1, maxJump: Float = 0
            var previousR: Float = 0.5, maxJumpR: Float = 0
            var last: (Float, Float) = (0, 0)
            for start in stride(from: 0, to: 64, by: partition) {
                for _ in start..<min(64, start + partition) {
                    last = splice.blend(left: 1, right: -0.5)
                    maxJump = max(maxJump, abs(last.0 - previous))
                    maxJumpR = max(maxJumpR, abs(last.1 - previousR))
                    previous = last.0; previousR = last.1
                }
            }
            check(maxJump == 0.0625 && maxJumpR == 0.03125 && last.0 == 1 && last.1 == -0.5 && !splice.active,
                  "R MONITOR: a queued input splice must remove the full-scale jump over 32 stereo frames regardless of partition")
        }
        var splice = MonitorSplice()
        splice.begin(left: 0.75, right: -0.75)
        _ = splice.blend(left: 0, right: 0)
        splice.reset()
        let silence = splice.blend(left: 0, right: 0)
        check(!splice.active && silence.0 == 0 && silence.1 == 0,
              "R MONITOR: feedback hold or device reset must not resurrect a previous sample")
        ones.removeAll(); twos.removeAll()
    }
}
