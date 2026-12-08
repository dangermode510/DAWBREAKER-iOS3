// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

private final class MonitorLatencyTestProcessor: AudioProcessor {
    let typeID = "test.monitor.latency"
    func prepare(sampleRate: Double, maximumFrames: Int) {}
    func reset() {}
    func setParameter(_ id: ParameterID, value: Double) {}
    var latencySamples: Int { 128 }
    func process(_ block: StereoBlock) {}
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
}

// MARK: - Self-test: input monitoring through a Session and the engine, R MONITOR
//
// The I key goes ON ↔ AUTO with one undo step and works on an unarmed track; AUTO monitors once
// the track is armed; the graph hears the input only on monitoring audio tracks; Low Latency
// Mode bypasses a plug-in over the limit on the monitored path (the track and the master), never
// touches the project's own bypass, and lets go when monitoring stops or is held; old projects
// open with AUTO. The pure rules: Tests/MonitorSelfTest.swift (also on Linux).

@MainActor extension SelfTest {
    static func monitorRegressions(_ check: (Bool, String) -> Void) {
        MonitorSelfTest.run(check)

        // A normal bypass preserves alignment. An automatic live bypass must instead carry
        // the input at sample zero, and its compensation plan must report zero insert latency.
        let latencySlot = SlotNode(instanceID: UUID(), processor: MonitorLatencyTestProcessor(), correlated: true, maximumFrames: 256)
        latencySlot.configureSmoothing(sampleRate: 48_000)
        var impulseL = [Float](repeating: 0, count: 256)
        var impulseR = [Float](repeating: 0, count: 256)
        func runImpulse() {
            impulseL = [Float](repeating: 0, count: 256)
            impulseR = [Float](repeating: 0, count: 256)
            impulseL[0] = 0.8; impulseR[0] = -0.4
            impulseL.withUnsafeMutableBufferPointer { l in
                impulseR.withUnsafeMutableBufferPointer { r in
                    latencySlot.process(StereoBlock(left: l.baseAddress!, right: r.baseAddress!, frames: 256))
                }
            }
        }
        latencySlot.setBypassed(true); latencySlot.inCircuit.snap()
        runImpulse()
        check(impulseL[0] == 0 && abs(impulseL[128] - 0.8) < 1e-6,
              "R MIDI LATENCY: ordinary bypass keeps the insert's latency for aligned playback")
        latencySlot.resetNested()
        latencySlot.setBypassed(true, lowLatency: true)
        latencySlot.inCircuit.snap(); latencySlot.directMix.snap()
        latencySlot.appliedLowLatencyBypass = true
        runImpulse()
        check(abs(impulseL[0] - 0.8) < 1e-6 && abs(impulseR[0] + 0.4) < 1e-6
              && abs(impulseL[128]) < 1e-6 && latencySlot.effectiveLatencySamples == 0,
              "R MIDI LATENCY: live bypass carries the first sample directly and reports zero latency")
        latencySlot.setBypassed(false)
        check(!latencySlot.directMix.isSettled && latencySlot.directMix.current > 0,
              "R MIDI LATENCY: leaving direct monitoring crossfades instead of switching instantly")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MONITOR-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        s.engine.softwareMonitoring = true          // whatever this iPad's Settings say
        s.addTrack(kind: .audio)
        s.addTrack(kind: .midi)
        guard let audio = s.project.tracks.last(where: { $0.kind == .audio })?.id,
              let midi = s.project.tracks.last(where: { $0.kind == .midi })?.id else {
            check(false, "R MONITOR: could not add the test tracks"); return
        }
        func entry(_ id: UUID) -> ChannelEntry? { s.engine.uiSnapshot?.tracks.first { $0.node.id == id } }

        // The I key.
        check(s.project.track(audio)?.monitor == .auto, "R MONITOR: a new audio track must start on AUTO")
        check(entry(audio)?.inputMonitor == false && s.engine.uiSnapshot?.anyInputMonitor == false,
              "R MONITOR: an unarmed AUTO track must not hear its input")
        s.toggleInputMonitoring(audio)
        check(s.project.track(audio)?.monitor == .on, "R MONITOR: tapping I must turn input monitoring on")
        check(entry(audio)?.inputMonitor == true && s.engine.monitoringWanted && s.engine.uiSnapshot?.anyInputMonitor == true,
              "R MONITOR: I on must monitor the track even though it is not armed")
        s.undo()
        check(s.project.track(audio)?.monitor == .auto && entry(audio)?.inputMonitor == false, "R MONITOR: undo must put I back to AUTO")
        s.setArmed(audio, true)
        check(entry(audio)?.inputMonitor == true, "R MONITOR: AUTO must monitor once the track is armed")
        s.setMonitor(audio, .off)
        check(entry(audio)?.inputMonitor == false, "R MONITOR: OFF must not monitor an armed track")
        s.setMonitor(audio, .auto)
        s.setArmed(audio, false)
        s.toggleInputMonitoring(midi)
        check(s.project.track(midi)?.monitor == .auto && entry(midi)?.inputMonitor == false, "R MONITOR: a MIDI track has no I key to turn on")

        // The I key's light from the track.
        s.setMonitor(audio, .on)
        if AppSettings.shared.softwareMonitoring, let t = s.project.track(audio) {
            check(s.monitorKeyState(t) == (s.monitorHold == nil ? .on : .held),
                  "R MONITOR: the I key must light (or show held) when I is on")
        }

        // Low Latency Mode: TUNE (1024 samples, 21 ms at 48 kHz) on the monitored track and the master.
        // The independent rack defaults off. Explicitly enable its TUNE child and the
        // outer insert so these checks exercise real latency rather than an already bypassed bay.
        var tuneState = Series500InsertState()
        tuneState.load(.internalModule(typeID: "danger.tune"), at: 0)
        tuneState.bays[0]?.bypassed = false
        for id in [audio, s.project.master.id, midi] {
            _ = s.addNative500(tuneState, channelID: id)
            if let index = s.project.track(id)?.rack.quickRange.first(where: {
                s.project.track(id)?.rack.slots[$0]?.source.internalTypeID == Series500Stock.typeID
            }) { s.setBypass(channelID: id, at: index, false) }
        }
        let tuneOn = { (id: UUID) in s.project.track(id)?.rack.quickLoaded.first {
            $0.source.internalTypeID == Series500Stock.typeID
        }?.instanceID }
        s.select(audio)
        s.engine.monitorHeld = false
        s.engine.lowLatencyMode = true
        s.engine.lowLatencyLimitMilliseconds = LowLatency.defaultLimitMilliseconds
        s.engine.apply(s.project)
        let bypassed = s.engine.lowLatencyBypassed
        check(tuneOn(audio).map(bypassed.contains) == true, "R MONITOR: Low Latency Mode must bypass a plug-in over the limit on the monitored track")
        check(tuneOn(s.project.master.id).map(bypassed.contains) == true, "R MONITOR: Low Latency Mode must bypass a plug-in over the limit on the master the input reaches")
        check(tuneOn(midi).map(bypassed.contains) == false, "R MONITOR: a track off the monitored path must keep its plug-ins")
        if let id = tuneOn(audio) {
            check(s.engine.uiSnapshot?.slot(id)?.appliedBypass == true
                  && s.engine.uiSnapshot?.slot(id)?.appliedLowLatencyBypass == true
                  && s.engine.uiSnapshot?.slot(id)?.effectiveLatencySamples == 0,
                  "R MONITOR: the live bypass reaches the slot and removes its reported latency")
        }
        check(s.project.track(audio)?.rack.quickLoaded.first { $0.source.internalTypeID == Series500Stock.typeID }?.bypassed == false, "R MONITOR: Low Latency Mode must never change the project's own bypass")
        s.engine.monitorHeld = true
        s.engine.apply(s.project)
        check(s.engine.lowLatencyBypassed.isEmpty, "R MONITOR: while monitoring is held nothing is heard, so nothing is bypassed")
        s.engine.monitorHeld = false
        s.engine.lowLatencyMode = false
        s.engine.apply(s.project)
        check(s.engine.lowLatencyBypassed.isEmpty, "R MONITOR: Low Latency Mode off must bypass nothing")
        s.engine.lowLatencyMode = true
        s.setMonitor(audio, .auto)
        s.engine.monitorHeld = false
        s.engine.apply(s.project)
        check(s.engine.lowLatencyBypassed.isEmpty && !s.engine.monitoringWanted, "R MONITOR: when monitoring stops every plug-in comes back")
        if let id = tuneOn(audio) {
            check(s.engine.uiSnapshot?.slot(id)?.appliedBypass == false, "R MONITOR: the plug-in must be back in the engine once monitoring stops")
        }
        s.engine.setLiveMIDITarget(midi)
        s.engine.apply(s.project)
        check(entry(midi)?.liveShift == true && entry(midi)?.compOutput == nil,
              "R MONITOR: an unarmed keyboard target must not wait in a compensation delay line")
        // What the next failure needs to say: which path kept its insert, and the insert's latency.
        func why() -> String {
            let latency = { (id: UUID) in tuneOn(id).flatMap { s.engine.uiSnapshot?.slot($0)?.processor.latencySamples } ?? -1 }
            return "got track \(tuneOn(midi).map(s.engine.lowLatencyBypassed.contains) ?? false) (\(latency(midi)) samples), "
                + "master \(tuneOn(s.project.master.id).map(s.engine.lowLatencyBypassed.contains) ?? false) (\(latency(s.project.master.id)) samples), "
                + "audio \(tuneOn(audio).map(s.engine.lowLatencyBypassed.contains) ?? false)"
        }
        check(tuneOn(midi).map(s.engine.lowLatencyBypassed.contains) == true
              && tuneOn(s.project.master.id).map(s.engine.lowLatencyBypassed.contains) == true,
              "R MONITOR: live MIDI must bypass high-latency inserts on its own and master paths without audio monitoring (\(why()))")
        s.engine.lowLatencyMode = false
        s.engine.apply(s.project)
        check(tuneOn(midi).map(s.engine.lowLatencyBypassed.contains) == true
              && tuneOn(s.project.master.id).map(s.engine.lowLatencyBypassed.contains) == true
              && tuneOn(audio).map(s.engine.lowLatencyBypassed.contains) == false,
              "R MIDI LATENCY: live keyboard and master bypass high-latency inserts even with Low Latency Mode off; audio input does not (\(why()))")
        s.select(audio)
        check(entry(midi)?.liveShift == false && s.engine.lowLatencyBypassed.isEmpty,
              "R MONITOR: changing selection away from MIDI restores normal compensation and inserts")
        s.select(midi)
        check(entry(midi)?.liveShift == true, "R MONITOR: selecting an unarmed MIDI instrument refreshes its live graph")

        // Old projects open with AUTO.
        if let saved = s.project.track(audio), let data = try? JSONEncoder().encode(saved),
           var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            json["monitor"] = nil
            if let stripped = try? JSONSerialization.data(withJSONObject: json),
               let t = try? JSONDecoder().decode(Track.self, from: stripped) {
                check(t.monitor == .auto, "R MONITOR: a project saved before input monitoring must open on AUTO")
            } else {
                check(false, "R MONITOR: a track without the monitor key must still open")
            }
        }
    }
}
