// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the Paint tool and the toolbar's scale keys (R PAINT, R SCALE KEYS)

@MainActor extension SelfTest {
    static func paintRegressions(_ check: (Bool, String) -> Void) {
        PaintStrokeSelfTest.run(check)

        check(ToolWindow.tracks.pieTools.contains(.paint) && ToolWindow.pianoRoll.pieTools.contains(.paint),
              "R PAINT: Paint must be in the Tracks area's and the piano roll's tools (keys and pie)")
        check(!ToolWindow.audioEditor.pieTools.contains(.paint), "R PAINT: the audio editor must not offer Paint")
        check(ToolWindow.pianoRoll.cmdTools.last == .stamp, "R PAINT: Stamp must stay the roll's last tool (its chord menu sits right of it)")
        check(ToolCursorShape.path(.paint) != nil, "R PAINT: the pointer must take the brush's shape")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-PAINT-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var m = Track(name: "KEYS", kind: .midi)
        m.regions = [Region(kind: .midi, name: "Old", startBeats: 8, lengthBeats: 4)]
        s.edit("Paint track") { $0.tracks.append(m) }

        s.setTool(.paint, window: .tracks)
        check(s.activeTool(.tracks) == .paint, "R PAINT: the Tracks Paint key must make Paint the pointer")
        s.setTool(.paint, window: .pianoRoll)
        check(s.activeTool(.pianoRoll) == .paint, "R PAINT: the piano roll's Paint key must make Paint the pointer")
        s.setTool(.pointer, window: .tracks); s.setTool(.pointer, window: .pianoRoll)

        s.history.clear()
        s.paintRegions(trackID: m.id, starts: [4, 0, 16], lengthBeats: 4)
        let regions = s.project.track(m.id)?.regions ?? []
        check(regions.count == 4 && regions.filter { $0.kind == .midi }.count == 4,
              "R PAINT: painted regions on a MIDI track must be MIDI regions")
        check(regions.map(\.startBeats).sorted() == [0, 4, 8, 16], "R PAINT: painted regions must start on the painted steps")
        check(s.history.canUndo && s.history.undoLabel == "Paint regions", "R PAINT: a whole stroke must be one undo step")
        check(s.selectedRegionIDs.count == 3, "R PAINT: the painted regions must be selected")
        s.undo()
        check(s.project.track(m.id)?.regions.count == 1 && !s.history.canUndo, "R PAINT: one undo must take the whole stroke back")
        s.paintRegions(trackID: m.id, starts: [], lengthBeats: 4)
        check(!s.history.canUndo, "R PAINT: a stroke that painted nothing must leave no undo step")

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
