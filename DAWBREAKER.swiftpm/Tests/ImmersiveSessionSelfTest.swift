// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: immersive mixing through a Session and the engine, R IMMERSIVE
//
// Mix › Immersive Mix turns on and off with one undo step and builds the engine's immersive
// master; a track that plays into the master is placed (and its 3D lanes appear), one that feeds
// an aux is not; Bed / Object counts against the 118-object budget; a 3D move is one undo step
// and reaches the channel's panner; the placement survives save and open; the knob scale goes
// there and back; a stereo project refuses an immersive export. The pure rules (panner, bus,
// binaural, loudness, resampler, files): Tests/ImmersiveSelfTest.swift (also on Linux).

@MainActor extension SelfTest {
    static func immersiveRegressions(_ check: (Bool, String) -> Void) {
        ImmersiveSelfTest.run(check)

        // The placement knobs' scale.
        for axis in ImmersiveAxis.allCases {
            for v in [axis.range.lowerBound, (axis.range.lowerBound + axis.range.upperBound) / 2, axis.range.upperBound] {
                let back = ImmersiveKnobScale.value(axis, ImmersiveKnobScale.normalized(axis, v))
                check(abs(back - v) < 0.01 || (axis == .lfe && v <= -119.5 && back <= -119.5),
                      "R IMMERSIVE: the \(axis.label) knob must give back the value it shows (\(v) → \(back))")
            }
        }
        check(abs(ImmersiveKnobScale.value(.lfe, 0.5) + 12.04) < 0.1, "R IMMERSIVE: the LFE knob's half-way must be about −12 dB")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-IMMERSIVE-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        s.addTrack(kind: .audio)
        s.addTrack(kind: .audio)
        guard let a = s.project.tracks.last?.id, let b = s.project.tracks.dropLast().last?.id else {
            check(false, "R IMMERSIVE: could not add the test tracks"); return
        }

        // A stereo project: no immersive export, nothing placed.
        var refused = false
        s.exportImmersive(ImmersiveExportOptions()) { refused = $0 == nil }
        check(refused, "R IMMERSIVE: a stereo project must refuse an immersive export")
        check(!s.project.isImmersivePlaced(a) && s.engine.uiSnapshot?.immersive == nil,
              "R IMMERSIVE: a stereo project must place nothing and build no immersive master")

        // The switch: one undo step, the engine's immersive master follows.
        s.setImmersive(true)
        check(s.project.immersive.enabled && s.engine.uiSnapshot?.immersive != nil,
              "R IMMERSIVE: Immersive Mix on must build the engine's immersive master")
        check(s.project.isImmersivePlaced(a) && s.live(a).immersivePlaced, "R IMMERSIVE: a track playing into the master must be placed")
        check(s.project.track(a)?.automationTargets.contains(.immersive(.z)) == true, "R IMMERSIVE: a placed track must offer the 3D Height lane")
        s.undo()
        check(!s.project.immersive.enabled && s.engine.uiSnapshot?.immersive == nil, "R IMMERSIVE: undo must turn Immersive Mix off again")
        s.redo()
        check(s.project.immersive.enabled, "R IMMERSIVE: redo must turn Immersive Mix back on")

        // A track feeding an aux is mixed there and placed with it.
        if let index = s.addSendBus(name: "IMM AUX"), index < s.project.buses.count {
            let aux = s.project.buses[index].id
            s.edit("Route to aux") { p in p.update(b) { $0.output = .bus(aux) } }
            check(!s.project.isImmersivePlaced(b), "R IMMERSIVE: a track that feeds an aux must not be placed itself")
            s.undo()
        }

        // Bed / Object and the budget.
        s.setImmersiveRole(a, .object)
        check(s.project.track(a)?.immersive.role == .object && s.project.immersiveObjectCount == ImmersiveChannels.objectsPerChannel,
              "R IMMERSIVE: an Object channel must take two objects")
        check(s.project.immersiveObjectChannels() == [a], "R IMMERSIVE: the object list must hold the Object channel")
        check(ImmersiveBudget.canMakeObject(s.project, b), "R IMMERSIVE: a second Object channel must fit the budget")
        s.undo()
        check(s.project.track(a)?.immersive.role == .bed, "R IMMERSIVE: undo must make the channel Bed again")

        // A move: one undo step, straight to the panner.
        s.beginGesture()
        s.setImmersivePosition(a, x: -0.5, y: -0.25)
        s.setImmersive(a, .z, 0.75)
        s.endGesture(label: "Move in 3D")
        let moved = s.project.track(a)?.immersive
        check(moved?.x == -0.5 && moved?.y == -0.25 && moved?.z == 0.75 && s.live(a).immersive == moved,
              "R IMMERSIVE: a 3D move must change the track's placement and its strip")
        let node = s.engine.uiSnapshot?.immersive?.pans.compactMap { $0 }.first { $0.id == a }
        check(node?.applied == moved, "R IMMERSIVE: a 3D move must be posted to the channel's panner")
        s.undo()
        check(s.project.track(a)?.immersive == ImmersivePlacement(), "R IMMERSIVE: one undo must take the whole move back")
        s.redo()

        // Save and open.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.immersive.enabled && back.track(a)?.immersive == moved, "R IMMERSIVE: the mix and placements must survive save and open")
        } else {
            check(false, "R IMMERSIVE: the immersive project must encode and decode")
        }

        // Reset and off.
        s.resetAllImmersive()
        check(s.project.track(a)?.immersive == ImmersivePlacement(), "R IMMERSIVE: Reset All must put every channel back at the front")
        s.setImmersive(false)
        check(!s.immersiveWindowOpen && s.engine.uiSnapshot?.immersive == nil, "R IMMERSIVE: Immersive Mix off must close the window and the master")
    }
}
