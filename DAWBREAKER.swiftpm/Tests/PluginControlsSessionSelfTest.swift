// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: a host control moves the sound through a real Session (R PLUGIN CONTROLS DSP)
//
// A track's test tone through each stock Audio FX, rendered by the real engine: the control the
// Quick Track cards, the generic list and Learn MIDI move (`Session.setPluginControl`) must change
// the level by what it says; the song saved and opened in a new engine must play the moved value;
// an automation lane holding the value (READ, playing) must sound the same as the hand move.
// Every parameter of every stock plug-in, through the real DSP: Tests/PluginDSPSelfTest.swift
// (also on Linux, tools/plugindsp/check.sh).

@MainActor extension SelfTest {
    static func pluginControlsDSPRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-PCD-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var t = Track(name: "DSP", kind: .audio)
        t.testSignal = TestSignal(frequencyHz: 1000, levelDecibels: -24)
        let tid = t.id
        s.edit("DSP track") { p in p.tracks.append(t); p.monitorLevel = 1 }

        func levelDB(_ engine: AudioEngine) -> Double { 20 * log10(Double(max(engine.offlinePeak(frames: 24_000, measureFrom: 12_000), 1e-9))) }

        // (plug-in, control, value, the change in level it must make)
        let cases: [(String, ParameterID, Double, Double)] = [
            (PrismEQProcessor.stockTypeID, PrismParam.output, -12, -12),
            (RedClipStock.descriptor.typeID, "redclip.4", -6, -6),
            ("danger.quadpress", "quadpress.output", -12, -12),
            ("danger.mangle", "mangle.output", -12, -12),
            ("danger.offset", "offset.output", -12, -12),
        ]
        for (typeID, id, value, change) in cases {
            let name = StockCatalog.descriptor(for: typeID)?.displayName ?? typeID
            guard s.loadEffect(typeID: typeID, channelID: tid, into: nil) == nil,
                  let slot = s.project.track(tid)?.rack.loaded.first(where: { $0.source.internalTypeID == typeID }) else {
                check(false, "R PLUGIN CONTROLS DSP: \(name) must load on a track"); continue
            }
            let instance = slot.instanceID
            check(s.pluginControlSpecs(instance).contains { $0.id == id }, "R PLUGIN CONTROLS DSP: \(name) offers \(id.rawValue) to the cards and the generic list")
            let before = levelDB(s.engine)
            // A card's knob (the generic list and Learn MIDI make the same call).
            s.setPluginControl(instance, id, value)
            let moved = levelDB(s.engine)
            check(abs(moved - before - change) < 1.5,
                  "R PLUGIN CONTROLS DSP: \(name) \(id.rawValue) → \(value) changes the sound by \(change) dB (got \(String(format: "%.1f", moved - before)))")
            check(abs((s.pluginControlValue(instance, id) ?? .nan) - value) < 1e-6, "R PLUGIN CONTROLS DSP: \(name) shows the moved value")

            // RECALL: the song saved and opened in a new engine plays the moved value.
            var saved = s.project
            s.engine.collectPluginStates(into: &saved)
            if let data = try? JSONEncoder().encode(saved), let reopened = try? JSONDecoder().decode(Project.self, from: data) {
                let fresh = AudioEngine()
                fresh.apply(reopened)
                check(abs(levelDB(fresh) - moved) < 0.5, "R PLUGIN CONTROLS DSP: \(name) plays the moved \(id.rawValue) after the song is reopened")
            } else {
                check(false, "R PLUGIN CONTROLS DSP: the song with \(name) must save and reopen")
            }

            // AUTOMATION: back to where it was, then a lane at the value, READ, playing.
            let spec = s.pluginControlSpecs(instance).first { $0.id == id }
            s.setPluginControl(instance, id, spec?.defaultValue ?? 0)
            check(abs(levelDB(s.engine) - before) < 0.5, "R PLUGIN CONTROLS DSP: \(name) comes back when the control goes back")
            let target = AutomationTarget.parameter(instance: instance, id: id)
            check(s.project.track(tid).map { s.automationTargets($0).contains(target) } == true, "R PLUGIN CONTROLS DSP: \(name) \(id.rawValue) can have a lane")
            s.addAutomationPoint(trackID: tid, target: target, beat: 0, value: value)
            s.setAutomationMode(tid, .read)
            s.engine.post(.play)
            let automated = levelDB(s.engine)
            s.engine.post(.stop)
            _ = s.engine.offlinePeak(frames: 512)
            check(abs(automated - moved) < 1, "R PLUGIN CONTROLS DSP: \(name)'s lane at \(value) sounds like the card moved there (\(String(format: "%.1f", automated)) vs \(String(format: "%.1f", moved)) dB)")
            s.clearAutomation(trackID: tid, target: target)
            if let index = s.project.track(tid)?.rack.slots.firstIndex(where: { $0?.instanceID == instance }) { s.removeEffect(channelID: tid, at: index) }
        }
    }
}
