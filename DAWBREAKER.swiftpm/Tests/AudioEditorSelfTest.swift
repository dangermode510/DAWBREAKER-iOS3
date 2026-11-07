// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the audio editor (Model/AudioEditing.swift)
//
// The commands behind the audio editor's toolbar, Selection and Functions menus, run on a
// throw-away session: selection rules, cut / copy / paste / delete (regions and a time range),
// trim limits, move, loop, repeat, overlaps, nudge, and one undo step per command.

@MainActor extension SelfTest {
    static func audioEditorRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-AE-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let m = s.audioEditor
        m.snap = .beat

        var t = Track(name: "AE", kind: .audio)
        let a = Region(kind: .audio, name: "A", startBeats: 0, lengthBeats: 8)
        let b = Region(kind: .audio, name: "B", startBeats: 8, lengthBeats: 4)
        let c = Region(kind: .audio, name: "C", startBeats: 16, lengthBeats: 4)
        t.regions = [a, b, c]
        s.edit("AE track") { $0.tracks.append(t) }
        let id = t.id
        func regions() -> [Region] { s.project.track(id)?.sortedRegions ?? [] }
        m.focus(on: id)

        check(s.audioSnap(1.4) == 1 && s.audioSnap(1.6) == 2, "R AUDIO EDITOR: positions must snap to the editor's grid")

        // Selection menu.
        s.audioSelectAll(id)
        check(m.selection == [a.id, b.id, c.id], "R AUDIO EDITOR: Select All must select every region on the track")
        m.selection = [b.id]
        s.audioSelectFollowingSameTrack(id)
        check(m.selection == [b.id, c.id], "R AUDIO EDITOR: Select All Following of Same Track must start at the selected region")
        s.edit("cycle") { $0.transport.loopStartBeats = 8; $0.transport.loopEndBeats = 16 }
        s.audioSelectInsideCycle(id)
        check(m.selection == [b.id], "R AUDIO EDITOR: Select All Inside Cycle must take only regions inside the locators")
        s.audioDeselectAll()
        check(m.selection.isEmpty && s.selectedRegionID == nil, "R AUDIO EDITOR: Deselect All must clear the selection")

        // Copy / paste keeps spacing; one undo step removes the paste.
        m.selection = [b.id, c.id]
        s.audioCopy(id)
        s.audioPaste(id, atBeat: 32)
        let pasted = regions().filter { $0.startBeats >= 32 }
        check(pasted.map(\.startBeats) == [32, 40] && pasted.map(\.lengthBeats) == [4, 4],
              "R AUDIO EDITOR: Paste must keep the copied regions' spacing (got \(pasted.map(\.startBeats)))")
        check(m.selection == Set(pasted.map(\.id)), "R AUDIO EDITOR: pasted regions must become the selection")
        s.undo()
        check(regions().count == 3, "R AUDIO EDITOR: one undo must remove a paste")

        // Cut removes; undo restores.
        m.selection = [c.id]
        s.audioCut(id)
        check(regions().map(\.id) == [a.id, b.id] && m.clipboard.count == 1, "R AUDIO EDITOR: Cut must remove the region and keep it on the clipboard")
        s.undo()
        check(regions().count == 3, "R AUDIO EDITOR: undo must bring a cut region back")

        // A time range: Delete removes just that section.
        m.selection = []
        m.range = 2...4
        s.audioDelete(id)
        let afterRange = regions()
        check(afterRange.map(\.startBeats) == [0, 4, 8, 16] && afterRange.first?.lengthBeats == 2 && afterRange[test: 1]?.offsetBeats == 4,
              "R AUDIO EDITOR: deleting a range must cut the region at its edges and remove the middle (got \(afterRange.map(\.startBeats)))")
        check(m.range == nil, "R AUDIO EDITOR: the range must clear after Delete")
        s.undo()
        check(regions().count == 3 && regions().first?.lengthBeats == 8, "R AUDIO EDITOR: one undo must restore a range delete")

        // Trim: an untrimmed region cannot start before its audio does.
        guard regions().count == 3 else { check(false, "R AUDIO EDITOR: undo must leave three regions to trim, move and loop"); return }
        s.audioTrim(regions()[1], trackID: id, leftTo: 6, commit: true)
        let trimmed = s.project.track(id)?.region(b.id)
        check(trimmed?.startBeats == 8 && trimmed?.offsetBeats == 0, "R AUDIO EDITOR: trimming must not reach before the file's start")
        if let r = regions()[test: 1] { s.audioTrim(r, trackID: id, leftTo: 9, commit: true) }
        let t2 = s.project.track(id)?.region(b.id)
        check(t2?.startBeats == 9 && t2?.lengthBeats == 3 && t2?.offsetBeats == 1, "R AUDIO EDITOR: trimming the start must keep the audio in place")
        s.undo()

        // Move: the selection moves together.
        let pair = regions().filter { $0.id == b.id || $0.id == c.id }
        s.audioMove(pair, trackID: id, by: 2.2, commit: true)
        check(s.project.track(id)?.region(b.id)?.startBeats == 10 && s.project.track(id)?.region(c.id)?.startBeats == 18,
              "R AUDIO EDITOR: moving a selection must move every selected region by the same snapped amount")
        s.undo()

        // Loop tool.
        if let r = regions()[test: 1] { s.audioLoop(r, trackID: id, rightTo: 16, commit: true) }
        let looped = s.project.track(id)?.region(b.id)
        check(looped?.looped == true && looped?.lengthBeats == 8 && looped?.loopLengthBeats == 4, "R AUDIO EDITOR: the Loop tool must repeat the region to the finger")
        s.undo()

        // Functions: Repeat, Remove Overlaps, Nudge, Copy tool.
        m.selection = [b.id]
        s.audioRepeat(id, times: 2)
        check(regions().filter { $0.name == "B" }.map(\.startBeats) == [8, 12, 16], "R AUDIO EDITOR: Repeat ×2 must add two copies end to end")
        s.undo()
        s.audioRemoveOverlaps(id)
        check(s.project.track(id)?.region(a.id)?.lengthBeats == 8, "R AUDIO EDITOR: Remove Overlaps must leave non-overlapping regions alone")
        s.audioNudge(id, beats: -1)
        check(s.project.track(id)?.region(b.id)?.startBeats == 7, "R AUDIO EDITOR: Nudge must move the selection")
        s.audioRemoveOverlaps(id)
        check(s.project.track(id)?.region(a.id)?.lengthBeats == 7, "R AUDIO EDITOR: Remove Overlaps must end a region where the next starts")
        s.undo(); s.undo()
        s.audioCopyDrag(regions()[test: 1].map { [$0] } ?? [], trackID: id, by: 16)
        check(regions().count == 4 && regions().contains { $0.startBeats == 24 && $0.name == "B" } && s.project.track(id)?.region(b.id)?.startBeats == 8,
              "R AUDIO EDITOR: the Copy tool must leave the original and add a copy where dropped")
        s.undo()

        // Split at playhead refuses when no region is under it; split tool cuts on the grid.
        s.audioSplit(id, at: 2.3)
        check(regions().map(\.startBeats) == [0, 2, 8, 16], "R AUDIO EDITOR: the Split tool must cut on the snap")
        s.undo()
        check(s.audioPeak(of: a) == nil, "R AUDIO EDITOR: a region without audio has no peak to normalize")
    }
}

// MARK: Takes and Folders, Chords

@MainActor extension SelfTest {
    static func audioTakesChordsRegressions(_ check: (Bool, String) -> Void) {
        // Chord detection on synthetic chords: C major then A minor, one second each.
        let rate = 48_000.0
        func tone(_ hz: [Double], seconds: Double) -> [Float] {
            (0..<Int(seconds * rate)).map { i in Float(hz.reduce(0) { $0 + 0.2 * sin(2 * .pi * $1 * Double(i) / rate) }) }
        }
        let audio = tone([261.63, 329.63, 392.00], seconds: 1) + tone([220.00, 261.63, 329.63], seconds: 1)
        let segs = ChordDetection.detect(audio, sampleRate: rate, windowFrames: Int(rate))
        let names = segs.map { ChordDetection.name(root: $0.root, quality: $0.quality) }
        check(names == ["C", "Am"], "R CHORDS: C major then A minor must read C, Am (got \(names))")
        check(ChordDetection.detect([Float](repeating: 0, count: 48_000), sampleRate: rate, windowFrames: 24_000).isEmpty, "R CHORDS: silence has no chords")
        check(ChordDetection.voicing(root: 0, quality: 1) == [48, 60, 63, 67], "R CHORDS: Cm voices as C3 + C4 Eb4 G4")

        // Chord Track notes follow the region's trim.
        var cr = Region(kind: .audio, name: "C", startBeats: 8, lengthBeats: 4, offsetBeats: 2)
        cr.chords = [ChordMark(startBeats: 0, lengthBeats: 4, root: 0, quality: 0), ChordMark(startBeats: 4, lengthBeats: 4, root: 9, quality: 1)]
        let notes = Session.chordNotes(cr)
        check(notes.filter { $0.startBeats == 0 }.count == 4 && notes.filter { $0.startBeats == 2 }.map(\.pitch).sorted() == [57, 69, 72, 76],
              "R CHORDS: chord-track notes must start where the chords sound in the trimmed region")

        // Take folders.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-TK-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let m = s.audioEditor
        m.snap = .beat
        let clipX = UUID(), clipY = UUID()
        var t = Track(name: "VOX", kind: .audio)
        let r1 = Region(kind: .audio, name: "One", startBeats: 0, lengthBeats: 8, audioClipID: clipX)
        let r2 = Region(kind: .audio, name: "Two", startBeats: 2, lengthBeats: 8, audioClipID: clipY)
        t.regions = [r1, r2]
        s.edit("TK track") { $0.tracks.append(t) }
        m.focus(on: t.id)
        m.selection = [r1.id, r2.id]
        s.audioPackTakeFolder(t.id)
        guard let f = s.project.track(t.id)?.regions.first, s.project.track(t.id)?.regions.count == 1 else {
            check(false, "R TAKES: Pack must leave one take folder"); return
        }
        check(f.isTakeFolder && f.takes.count == 2 && f.startBeats == 0 && f.lengthBeats == 10, "R TAKES: the folder must span every take")
        check(f.audioClipID == clipY && f.offsetBeats == -2 && f.takes.map(\.delta) == [-2, 0], "R TAKES: the last take plays, lined up where it was recorded")
        s.audioSelectTake(t.id, 0)
        let f0 = s.project.track(t.id)?.region(f.id)
        check(f0?.audioClipID == clipX && f0?.offsetBeats == 0 && f0?.takes.map(\.delta) == [0, 2], "R TAKES: choosing a take must play its audio, still lined up")
        s.audioStepTake(t.id, by: 1)
        check(s.project.track(t.id)?.region(f.id)?.audioClipID == clipY, "R TAKES: Next Take must step (and wrap)")
        // Comp: split, then a different take in each piece.
        s.audioSplit(t.id, at: 4)
        let pieces = s.project.track(t.id)?.sortedRegions ?? []
        check(pieces.count == 2 && pieces.allSatisfy(\.isTakeFolder), "R TAKES: splitting a folder must keep the takes in both pieces")
        if pieces.count == 2 {
            m.selection = [pieces[0].id]
            s.audioSelectTake(t.id, 0)
            let a = s.project.track(t.id)?.region(pieces[0].id), b = s.project.track(t.id)?.region(pieces[1].id)
            check(a?.audioClipID == clipX && b?.audioClipID == clipY && b?.offsetBeats == 2, "R TAKES: each comp piece must play its own take, in time")
            m.selection = [pieces[1].id]
            s.audioUnpackToTracks(t.id)
            let extra = s.project.tracks.first { $0.name.hasPrefix("VOX Take") }
            check(extra?.regions.first?.audioClipID == clipX && extra?.regions.first?.offsetBeats == 4 && s.project.track(t.id)?.region(pieces[1].id)?.isTakeFolder == false,
                  "R TAKES: Unpack must put the other take on a new track, lined up, and keep the active one")
            m.selection = [pieces[0].id]
            s.audioFlatten(t.id)
            check(s.project.track(t.id)?.region(pieces[0].id)?.takes.isEmpty == true && s.project.track(t.id)?.region(pieces[0].id)?.audioClipID == clipX,
                  "R TAKES: Flatten must keep the active take as a plain region")
        }
    }
}
