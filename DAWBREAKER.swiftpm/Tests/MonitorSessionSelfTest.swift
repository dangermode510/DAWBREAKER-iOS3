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

        // A bypass preserves alignment: the dry path keeps the insert's delay, and the slot
        // still reports it, so delay compensation never shifts when a plug-in is switched out.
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
        check(latencySlot.latencySamples == 128, "R MIDI LATENCY: a bypassed insert still reports its latency")
        latencySlot.setBypassed(false)
        check(!latencySlot.inCircuit.isSettled, "R MIDI LATENCY: returning to the insert crossfades instead of switching instantly")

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
        // No plug-in is ever taken out for its delay: not on the monitored track, not on the
        // master, not on a live keyboard's path, with Low Latency Mode on or off.
        // The session re-reads Low Latency Mode from Settings on every sync, so set it there.
        let savedMode = AppSettings.shared.lowLatencyMode
        defer { AppSettings.shared.lowLatencyMode = savedMode }
        func mode(_ on: Bool) { AppSettings.shared.lowLatencyMode = on; s.engine.lowLatencyMode = on }
        func allIn() -> Bool {
            [audio, s.project.master.id, midi].allSatisfy { id in
                tuneOn(id).flatMap { s.engine.uiSnapshot?.slot($0) }.map { !$0.appliedBypass && $0.latencySamples > 240 } == true
            }
        }
        s.select(audio)
        s.engine.monitorHeld = false
        mode(true)
        s.engine.apply(s.project)
        check(s.engine.monitoringWanted && allIn(), "R MONITOR: Low Latency Mode must keep every plug-in in, whatever its latency")
        check(s.project.track(audio)?.rack.quickLoaded.first { $0.source.internalTypeID == Series500Stock.typeID }?.bypassed == false,
              "R MONITOR: Low Latency Mode must never change the project's own bypass")
        s.engine.monitorHeld = true
        s.engine.apply(s.project)
        check(allIn(), "R MONITOR: held monitoring keeps every plug-in in")
        s.engine.monitorHeld = false
        mode(false)
        s.engine.apply(s.project)
        check(allIn(), "R MONITOR: Low Latency Mode off keeps every plug-in in")
        s.setMonitor(audio, .auto)
        s.engine.apply(s.project)

        // A selected (unarmed) instrument: with Low Latency Mode off, picking it changes
        // nothing in the graph, so its timing and sound stay put. With the mode on, the
        // low-latency path is available without removing the normal playback delays or plug-ins.
        s.select(midi)
        check(entry(midi)?.liveShift == false && allIn(),
              "R MIDI LATENCY: with Low Latency Mode off, selecting an instrument must not retime it or take plug-ins out")
        mode(true)
        s.engine.apply(s.project)
        check(entry(midi)?.liveShift == true && entry(midi)?.midiLiveTiming == true && allIn(),
              "R MIDI LATENCY: the selected instrument keeps its live and compensated playback paths, with all plug-ins in")
        check(MIDILiveTiming.bypassCompensation(livePath: true, playing: false, recording: false, hasWrittenPlayback: true)
              && MIDILiveTiming.bypassCompensation(livePath: true, playing: true, recording: true, hasWrittenPlayback: true)
              && !MIDILiveTiming.bypassCompensation(livePath: true, playing: true, recording: false, hasWrittenPlayback: true),
              "R MIDI LATENCY: selected track auditions and records live, but ordinary playback stays on the click")
        s.select(audio)
        check(entry(midi)?.liveShift == false && allIn(),
              "R MONITOR: changing selection away from MIDI restores normal compensation")
        s.select(midi)
        check(entry(midi)?.liveShift == true, "R MONITOR: with Low Latency Mode on, selecting an instrument refreshes its live graph")
        mode(false)
        s.engine.apply(s.project)

        // PITCHLINE tracks through its normal insert, including on a summing output/master.
        // The saved HQ choice remains in the project, not changed by the monitor path.
        var pitchProject = s.project
        let hqState = KitState(values: ["pitchline.mode": 2, "pitchline.style": 0]).encoded()
        var pitchIDs: [UUID: UUID] = [:]
        for id in [audio, pitchProject.master.id, midi] {
            pitchProject.update(id) { t in
                guard let slot = try? t.rack.add(.internalModule(typeID: "danger.pitchline")),
                      let i = t.rack.slots.firstIndex(where: { $0?.instanceID == slot.instanceID }) else { return }
                t.rack.slots[i]?.auState = hqState
                t.rack.slots[i]?.bypassed = false
                pitchIDs[id] = slot.instanceID
            }
        }
        let pitchEngine = AudioEngine()
        pitchEngine.softwareMonitoring = true
        pitchProject.update(audio) { t in t.monitor = .auto; t.recordArmed = true }
        pitchEngine.lowLatencyMode = true
        pitchEngine.monitorHeld = false
        pitchEngine.apply(pitchProject)
        func pitchSlot(_ channel: UUID) -> SlotNode? {
            pitchIDs[channel].flatMap { pitchEngine.uiSnapshot?.slot($0) }
        }
        let livePitch = pitchSlot(audio), liveMaster = pitchSlot(pitchProject.master.id)
        check(pitchIDs.count == 3 && livePitch?.pitchLineConfiguration?.mode == 0
              && liveMaster?.pitchLineConfiguration?.mode == 0 && pitchSlot(midi)?.pitchLineConfiguration?.mode == 2,
              "R PITCHLINE MONITOR: armed audio and its output use LIVE, unrelated tracks use the saved HQ")
        check(livePitch?.appliedBypass == false && livePitch?.isStale == false && liveMaster?.isStale == false,
              "R PITCHLINE MONITOR: the insert remains connected with aligned dry latency")
        pitchEngine.monitorHeld = true
        pitchEngine.apply(pitchProject)
        check(pitchSlot(audio)?.pitchLineConfiguration?.mode == 2 &&
              pitchSlot(audio)?.isStale == false && livePitch?.pitchLineConfiguration?.mode == 0,
              "R PITCHLINE MONITOR: feedback hold restores HQ in the new graph without changing the previous node")
        pitchEngine.monitorHeld = false
        pitchProject.update(audio) { $0.monitor = .off }
        pitchEngine.apply(pitchProject)
        check(pitchSlot(audio)?.pitchLineConfiguration?.mode == 2 && pitchEngine.monitoringWanted == false,
              "R PITCHLINE MONITOR: manual OFF is respected even while record armed")
        pitchProject.update(audio) { $0.monitor = .auto }
        pitchEngine.lowLatencyMode = false
        pitchEngine.apply(pitchProject)
        check(pitchSlot(audio)?.pitchLineConfiguration?.mode == 2 && pitchEngine.monitoringWanted,
              "R PITCHLINE MONITOR: user keeps HQ if Low Latency Mode is OFF")
        pitchEngine.lowLatencyMode = true
        pitchEngine.softwareMonitoring = false
        pitchEngine.apply(pitchProject)
        check(pitchSlot(audio)?.pitchLineConfiguration?.mode == 2 && !pitchEngine.monitoringWanted,
              "R PITCHLINE MONITOR: disabled software monitoring stays disabled")
        check(pitchProject.track(audio)?.rack.slots.compactMap { $0 }.first { $0.instanceID == pitchIDs[audio] }?.auState == hqState,
              "R PITCHLINE MONITOR: live mode never rewrites saved mode or style")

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
