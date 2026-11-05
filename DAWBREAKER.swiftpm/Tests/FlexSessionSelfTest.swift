// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Follow Tempo, Fit to Tempo, Stretch Mode, slicing and the Stretch tool
//
// The DSP lines are FlexSelfTest (also run on Linux by tools/flex/check.sh); these are the
// region-menu edits through a real Session: nothing moves when Follow Tempo turns on, a BPM
// change leaves a following region on its beats, Fit to Tempo takes the detected tempo, the
// slices keep their audio where it was, and old projects open with Follow Tempo off.

@MainActor extension SelfTest {
    static func flexRegressions(_ check: (Bool, String) -> Void) {
        FlexSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-FLEX-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let clip = AudioClip(name: "Loop", fileName: "loop.wav", sampleRate: 48000, frames: 192_000, channels: 2)   // 4 s
        var t = Track(name: "Flex", kind: .audio)
        let r = Region(kind: .audio, name: "Loop", startBeats: 4, lengthBeats: 8, audioClipID: clip.id)
        t.regions = [r]
        s.edit("flex setup") { p in p.tempo = 120; p.audioClips.append(clip); p.tracks.append(t) }
        func region() -> Region? { s.project.track(t.id)?.region(r.id) }

        // Follow Tempo on: nothing moves; a tempo change keeps its beats.
        s.setFollowTempo(regionID: r.id, trackID: t.id, on: true)
        check(region()?.followsTempo == true && region()?.sourceTempo == 120 && region()?.lengthBeats == 8 && region()?.startBeats == 4,
              "R FOLLOW TEMPO: turning it on must keep the region where it is, measured at the tempo it plays at")
        s.edit("tempo") { $0.tempo = 100 }
        check(region()?.lengthBeats == 8 && region()?.startBeats == 4
              && abs((region()?.flexMap(projectTempo: 100).seconds(atBeat: 8) ?? 0) - 4) < 1e-9,
              "R FOLLOW TEMPO: 120 → 100 BPM must leave the region on its 8 beats, still holding the whole 4 s")
        // Off again: plays at its own speed, resized to the same audio at 100 BPM (4 s = 6.67 beats).
        s.setFollowTempo(regionID: r.id, trackID: t.id, on: false)
        check(region()?.followTempo == false && abs((region()?.lengthBeats ?? 0) - 4 * 100 / 60) < 1e-9,
              "R FOLLOW TEMPO: turning it off must keep the same audio in the region at the project tempo")

        // Fit to Tempo from a detected 98 BPM: beats become 98 BPM beats, follows from then on.
        s.edit("reset") { p in p.tempo = 120; p.update(t.id) { $0.update(region: r.id) { $0 = r } } }
        s.fit(regionID: r.id, trackID: t.id, clipID: clip.id, detected: 98)
        check(region()?.followsTempo == true && region()?.sourceTempo == 98 && abs((region()?.lengthBeats ?? 0) - 4 * 98 / 60) < 1e-9
              && s.project.audioClips.first { $0.id == clip.id }?.detectedTempo == 98,
              "R FIT TO TEMPO: a 98 BPM loop must follow from 98 BPM and hold 4 s = 6.53 of its beats")
        s.fit(regionID: r.id, trackID: t.id, clipID: clip.id, detected: 49)
        check(region()?.sourceTempo == 98, "R FIT TO TEMPO: a half-time reading must be taken as double time")

        // Stretch Mode.
        s.setStretchMode(regionID: r.id, trackID: t.id, .slice)
        check(region()?.stretchMode == .slice, "R STRETCH MODE: the region menu must set the region's algorithm")

        // Slicing: cuts keep each piece's audio where it was.
        s.edit("reset") { p in p.update(t.id) { $0.update(region: r.id) { $0 = r } } }
        s.sliceToGrid(regionID: r.id, trackID: t.id, grid: 2)
        let pieces = s.project.track(t.id)?.sortedRegions ?? []
        check(pieces.count == 4 && pieces.map(\.startBeats) == [4, 6, 8, 10] && pieces.map(\.offsetBeats) == [0, 2, 4, 6]
              && pieces.allSatisfy { $0.lengthBeats == 2 },
              "R SLICE: Slice to Grid (2 beats) must cut an 8-beat region into 4 pieces that keep their audio in place")
        let faded: Region = { var x = r; x.fadeInBeats = 1; x.fadeOutBeats = 1; return x }()
        let cut = faded.sliced(at: [5, 9, 5.001, 30])
        check(cut.count == 3 && cut[0].fadeInBeats == 1 && cut[0].fadeOutBeats == 0 && cut[2].fadeOutBeats == 1 && cut[1].fadeInBeats == 0,
              "R SLICE: pieces keep the fade-in on the first and the fade-out on the last; slivers and outside cuts are dropped")
        s.undo()
        check(s.project.track(t.id)?.regions.count == 1, "R SLICE: undo must put the region back whole")

        // Slice markers drawn where the audio plays them (Follow Tempo at 120 → 100).
        s.edit("markers") { p in
            if let i = p.audioClips.firstIndex(where: { $0.id == clip.id }) { p.audioClips[i].transients = [0.5, 1.0, 2.0] }
            p.update(t.id) { $0.update(region: r.id) { $0 = r; $0.followTempo = true; $0.sourceTempo = 120 } }
            p.tempo = 100
        }
        if let reg = region() {
            check(s.sliceMarkerBeats(for: reg).map(\.beat) == [5, 6, 8],
                  "R SLICE MARKERS: hits at 0.5, 1, 2 s of a 120 BPM loop must sit on beats 1, 2, 4 of the region at any tempo")
        }

        // Quantize: hits pulled onto the grid become warp markers.
        s.edit("tempo back") { $0.tempo = 120 }
        s.edit("near") { p in
            if let i = p.audioClips.firstIndex(where: { $0.id == clip.id }) { p.audioClips[i].transients = [0.47, 1.04, 1.52] }
        }
        s.quantizeSlices(regionID: r.id, trackID: t.id, grid: 1)
        check(region()?.warpMarkers.map(\.beat) == [1, 2, 3], "R QUANTIZE: hits near beats 1, 2, 3 must be pinned to them")
        s.clearWarpMarkers(regionID: r.id, trackID: t.id)
        check(region()?.warpMarkers.isEmpty == true, "R QUANTIZE: Clear Warp Markers must remove them")

        // Stretch tool / ⌥-drag on audio: twice as long = its audio counted at twice its tempo, so it plays half speed.
        s.edit("reset") { p in p.update(t.id) { $0.update(region: r.id) { $0 = r } } }
        s.stretchRegion(r.id, trackID: t.id, original: r, rightEdgeTo: 20, commit: true)
        check(region()?.lengthBeats == 16 && region()?.sourceTempo == 240 && region()?.followTempo == true,
              "R STRETCH TOOL: dragging an audio region to twice its length must play it at half speed, pitch kept (Follow Tempo)")

        // Flex Off: picking Follow Tempo from the menu turns Flex on and follows (never a dead item).
        s.updateSettings { $0.flexMode = .flexOff }
        s.edit("reset") { p in p.update(t.id) { $0.update(region: r.id) { $0 = r } } }
        s.setFollowTempo(regionID: r.id, trackID: t.id, on: true)
        check(region()?.followTempo == true && s.project.settings.flexMode.flexOn,
              "R FOLLOW TEMPO: with Flex Off, Follow Tempo from the menu must turn Flex on and follow")
        s.updateSettings { $0.flexMode = .flexOnSmartTempoOff }

        // Older projects open with Follow Tempo off and Auto.
        let old = #"{"kind":"audio","name":"x","startBeats":0,"lengthBeats":4}"#
        let decoded = try? JSONDecoder().decode(Region.self, from: Data(old.utf8))
        check(decoded?.followTempo == false && decoded?.stretchMode == .auto && decoded?.warpMarkers.isEmpty == true,
              "R FOLLOW TEMPO: an older project's region must open with Follow Tempo off")
        let saved = { var x = r; x.followTempo = true; x.sourceTempo = 97; x.stretchMode = .polyphonic
                      x.warpMarkers = [WarpMarker(sourceSeconds: 1, beat: 2)]; return x }()
        let round = (try? JSONEncoder().encode(saved)).flatMap { try? JSONDecoder().decode(Region.self, from: $0) }
        check(round == saved, "R FOLLOW TEMPO: Follow Tempo, its tempo, Stretch Mode and warp markers must save and load")
    }
}
