// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Paint and Clip Gain tools and the toolbar's scale keys (R PAINT, R CLIP GAIN, R SCALE KEYS)

@MainActor extension SelfTest {
    static func paintRegressions(_ check: (Bool, String) -> Void) {
        PaintStrokeSelfTest.run(check)

        check(ToolWindow.pianoRoll.pieTools.contains(.paint) && !ToolWindow.tracks.pieTools.contains(.paint),
              "R PAINT: Paint must be in the piano roll's tools only (Clip Gain holds its Tracks slot)")
        check(ToolWindow.tracks.cmdTools == [.pencil, .gain, .scissors, .fade, .eraser],
              "R CLIP GAIN: Clip Gain must sit where the Tracks area's Paint was (keys and pie)")
        check(!ToolWindow.audioEditor.pieTools.contains(.paint), "R PAINT: the audio editor must not offer Paint")
        check(ToolWindow.pianoRoll.cmdTools.last == .stamp, "R PAINT: Stamp must stay the roll's last tool (its chord menu sits right of it)")
        check(ToolCursorShape.path(.paint) != nil, "R PAINT: the pointer must take the brush's shape")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-PAINT-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var m = Track(name: "KEYS", kind: .midi)
        m.regions = [Region(kind: .midi, name: "Old", startBeats: 8, lengthBeats: 4)]
        s.edit("Paint track") { $0.tracks.append(m) }

        s.setTool(.gain, window: .tracks)
        check(s.activeTool(.tracks) == .gain, "R CLIP GAIN: the touch pie's Clip Gain must make Clip Gain the pointer")
        s.setTool(.paint, window: .tracks)
        check(s.activeTool(.tracks) == .gain, "R PAINT: the Tracks area must not take Paint any more")
        s.setTool(.paint, window: .pianoRoll)
        check(s.activeTool(.pianoRoll) == .paint, "R PAINT: the touch pie's Paint must make Paint the pointer")
        s.setTool(.pointer, window: .tracks); s.setTool(.pointer, window: .pianoRoll)

        // Clip gain drag (badge or tool): every selected audio clip moves by the same amount from
        // where it began, live steps leave no undo, the last is one undo step.
        var a = Track(name: "VOX", kind: .audio)
        var c1 = Region(kind: .audio, name: "A", startBeats: 0, lengthBeats: 4); c1.gainDecibels = -3
        let c2 = Region(kind: .audio, name: "B", startBeats: 4, lengthBeats: 4)
        a.regions = [c1, c2]
        s.edit("Gain track") { $0.tracks.append(a) }
        s.selectedRegionIDs = [c1.id, c2.id]; s.selectedRegionID = c1.id
        s.history.clear()
        let origins = s.clipGainOrigins(regionID: c1.id, trackID: a.id)
        check(origins.count == 2 && origins[c1.id]?.decibels == -3, "R CLIP GAIN: a drag on a selected clip must take every selected audio clip")
        s.setClipGain(origins, delta: 2, anchor: c1.id, commit: false)
        check(s.project.track(a.id)?.region(c1.id)?.gainDecibels == -1 && !s.history.canUndo, "R CLIP GAIN: a live step must show without an undo step")
        s.setClipGain(origins, delta: 4.5, anchor: c1.id, commit: true)
        let g = s.project.track(a.id).map { t in t.regions.map(\.gainDecibels) } ?? []
        check(g == [1.5, 4.5] && s.history.undoLabel == "Clip Gain", "R CLIP GAIN: the drag must land on both clips as one undo step")
        s.undo()
        check(s.project.track(a.id)?.region(c1.id)?.gainDecibels == -3 && s.project.track(a.id)?.region(c2.id)?.gainDecibels == 0,
              "R CLIP GAIN: one undo must put every clip's gain back")
        s.selectedRegionIDs = []; s.selectedRegionID = nil

        // The toolbar's scale keys: Snap to Scale is Scale Lock; its options switch it on.
        s.setKey(root: 2, scaleID: "minor", scaleLock: false, mapToWhites: false, rejectOut: false)
        check(s.project.key.root == 2 && !s.project.key.scaleLock, "R SCALE KEYS: the key menu must keep the project's key (D minor)")
        s.setKey(rejectOut: true)
        check(s.project.key.scaleLock && s.project.key.rejectOut, "R SCALE KEYS: Reject Out must switch Snap to Scale on")
        s.setKey(scaleLock: false)
        s.setKey(mapToWhites: true)
        check(s.project.key.scaleLock && s.project.key.mapToWhites, "R SCALE KEYS: Map to White must switch Snap to Scale on")
        let k = s.project.key
        check(MusicScale.liveNote(61, mask: k.mask, root: k.root, mapToWhites: false, rejectOut: true) == nil,
              "R SCALE KEYS: Reject Out must drop a live C# in D minor")
        check(s.scaleLockPitch(61, startBeats: 0, lengthBeats: 1, regionID: UUID(), trackID: m.id) != 61,
              "R SCALE KEYS: a note drawn off the scale must land on it while Snap to Scale is on")
        s.setKey(scaleLock: false, mapToWhites: false, rejectOut: false)
    }
}
