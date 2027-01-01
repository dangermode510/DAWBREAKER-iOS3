// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Self-test: the PROJECTS page
//
// Tapping a tape only reads its file (the open song stays open); OPEN PROJECT opens it. An empty
// song can't be dubbed. Deleting a project (swipe to delete) removes its file and autosave;
// deleting the open one parks the studio, even after the last tape. DUB
// offers every format, and a FLAC dub reads back with the mix's length and level.

@MainActor extension SelfTest {
    static func projectsDeckRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-PROJECTS-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let deck = s.projectsDeck

        func make(_ name: String) -> (url: URL, id: UUID) {
            s.newProject(); s.renameProject(name); s.save()
            return (s.store.url(for: s.project), s.project.id)
        }
        let fm = FileManager.default
        let a = make("Delete A"), b = make("Delete B"), c = make("Delete C")

        // Picking a tape only reads its file: the open song stays open, nothing of the picked one loads.
        deck.select(b.url)
        check(s.project.id == c.id && deck.song?.id == b.id && deck.projectURL?.standardizedFileURL == b.url.standardizedFileURL,
              "R PROJECTS: tapping a tape must pick it without opening it")
        var dubbed = true
        deck.dub(.wav) { dubbed = $0 != nil }
        check(!dubbed && !deck.dubbing && s.project.id == c.id, "R PROJECTS: an empty song must not be dubbed (and must not open)")
        var opened = false
        deck.openSong(b.url) { opened = true }
        check(opened && s.project.id == b.id, "R PROJECTS: OPEN PROJECT must open the picked song")
        deck.openSong(c.url) { }

        try? fm.createDirectory(at: s.store.autosaveFolder, withIntermediateDirectories: true)
        let cAuto = s.store.autosaveFolder.appendingPathComponent("\(c.id.uuidString).dawbreaker")
        fm.createFile(atPath: cAuto.path, contents: Data([0]))
        // A closed project: its file goes, the open project stays; picked, it is let go.
        deck.select(a.url)
        s.deleteProject(at: a.url)
        check(!fm.fileExists(atPath: a.url.path) && deck.projectURL == nil && deck.song == nil && deck.arrangementPreview == nil,
              "R PROJECTS: deleting a project must remove its file and unpick it")
        check(s.project.id == c.id, "R PROJECTS: deleting a closed project must leave the open one open")
        // The open project: file + autosave gone, no other tape opens.
        let deleted = s.deleteProject(at: c.url)
        check(!fm.fileExists(atPath: c.url.path) && !fm.fileExists(atPath: cAuto.path),
              "R PROJECTS: deleting the open project must remove its file and its autosave")
        check(deleted && s.studioIsParked && s.project.id != b.id,
              "R PROJECTS: deleting the open tape must not open another tape")
        s.deleteProject(at: b.url)
        check(!fm.fileExists(atPath: b.url.path) && s.studioIsParked && s.store.listProjects().isEmpty,
              "R PROJECTS: deleting the last tape leaves the manager empty")
        // A real saved Untitled is not the blank launch placeholder.
        var untitled = Project.new(name: "Untitled")
        untitled.tempo = 87
        untitled.tracks = [Track(name: "Actual audio", kind: .audio)]
        do {
            try s.store.save(untitled)
            let url = s.store.url(for: untitled)
            let bytes = try Data(contentsOf: url)
            s.enterProjectsManager()
            s.appLeaving()
            check(s.studioIsParked && (try? Data(contentsOf: url)) == bytes &&
                  s.store.listProjects().count == 1, "R PROJECTS: visiting manager does not write a placeholder over an existing tape")
            deck.select(url)
            check(s.studioIsParked && deck.song?.id == untitled.id, "R PROJECTS: selecting Untitled only reads the real saved tape")
            var openedRealTape = false
            deck.openSong(url) { openedRealTape = true }
            check(openedRealTape && s.project.id == untitled.id && s.project.tracks.count == 1 && s.project.tempo == 87,
                  "R PROJECTS: Open reads the actual Untitled project and not the placeholder")
            s.enterProjectsManager()
            check(s.studioIsParked && s.store.listProjects().count == 1, "R PROJECTS: return to manager closes the saved song without creating a tape")
        } catch { check(false, "R PROJECTS: saved Untitled fixture failed \(error)") }

        // Thumbnail is made from the selected disk tape, not the parked studio.
        // The audio source has metadata but is missing on disk: picking must not load it.
        var snapshot = Project.new(name: "Arrangement Preview")
        snapshot.timeSignature.beatsPerBar = 3
        var midi = Track(name: "No names drawn", kind: .midi)
        midi.color = .green
        midi.regions = [Region(kind: .midi, name: "MIDI", startBeats: 3, lengthBeats: 2)]
        var audio = Track(name: "No names drawn either", kind: .audio)
        audio.color = .blue
        let missing = AudioClip(name: "Missing source", fileName: "preview-missing.wav",
                                sampleRate: 48000, frames: 144000, channels: 2)
        snapshot.audioClips = [missing]
        var take = Region(kind: .audio, name: "Missing source", startBeats: 9, lengthBeats: 6, audioClipID: missing.id)
        take.color = .orange
        audio.regions = [take]
        snapshot.tracks = [midi, audio]
        do {
            try s.store.save(snapshot)
            let url = s.store.url(for: snapshot)
            let originalBytes = try Data(contentsOf: url)
            let parkedID = s.project.id
            deck.select(url)
            let image = deck.arrangementPreview
            check(image?.projectID == snapshot.id && image?.trackCount == 2 &&
                  image?.rows.map(\.color) == [.green, .blue] && image?.regionCount == 2 &&
                  image?.rows[0].clips.first?.kind == .midi && image?.rows[0].clips.first?.start == 3 &&
                  image?.rows[1].clips.first?.kind == .audio && image?.rows[1].clips.first?.end == 15 &&
                  image?.rows[1].clips.first?.color == .orange && image?.bars == 5,
                  "R PROJECT PREVIEW: track order, colours, MIDI/audio ranges and actual meter from disk")
            check(s.studioIsParked && s.project.id == parkedID && (try? Data(contentsOf: url)) == originalBytes,
                  "R PROJECT PREVIEW: selecting is read-only and the studio remains parked")
            snapshot.tracks[1].regions[0].startBeats = 18
            // No alias to the mutable project value; only a subsequent persisted selection refreshes.
            check(deck.arrangementPreview == image, "R PROJECT PREVIEW: unsaved model edits do not change the snapshot")
            try s.store.save(snapshot)
            deck.select(url)
            check(deck.arrangementPreview?.rows[1].clips.first?.start == 18 &&
                  deck.arrangementPreview?.bars == 8 && s.project.id == parkedID,
                  "R PROJECT PREVIEW: selecting again after save refreshes edited clip positions")
            deck.clearSelection()
            check(deck.arrangementPreview == nil, "R PROJECT PREVIEW: clearing selection also clears the miniature")
            deck.select(url)
            s.deleteProject(at: url)
            check(deck.arrangementPreview == nil && deck.projectURL == nil,
                  "R PROJECT PREVIEW: deleting selected tape cannot leave a stale miniature")
        } catch { check(false, "R PROJECT PREVIEW: saved fixture failed \(error)") }


        var damaged = Project.new(name: "Recoverable Tape")
        damaged.tempo = 103
        do {
            try s.store.save(damaged)
            _ = try s.store.saveVersion(damaged, name: "Before damage")
            let url = s.store.url(for: damaged)
            let corrupt = Data("not a project".utf8)
            try corrupt.write(to: url, options: .atomic)
            let preview = deck.tapePreview(url)
            check(preview?.recoverable == true && preview?.project.id == damaged.id && s.studioIsParked,
                  "R PROJECTS: unreadable tape with a valid backup stays visible without loading")
            deck.select(url)
            check(deck.projectURL?.lastPathComponent == url.lastPathComponent && deck.song?.tempo == 103 && deck.arrangementPreview?.projectID == damaged.id,
                  "R PROJECTS: recovery metadata selects the actual saved tape")
            var opened = false
            deck.openSong(url) { opened = true }
            check(opened && s.project.id == damaged.id && s.project.tempo == 103 &&
                  (try? Data(contentsOf: url)) == corrupt,
                  "R PROJECTS: explicit Open restores the version and preserves damaged original until save")
            s.enterProjectsManager()
        } catch { check(false, "R PROJECTS: recovery fixture failed \(error)") }

        // DUB formats.
        check(DubFormat.allCases.count == 11 && DubFormat.allCases.contains(.flac) && DubFormat.flac.isLossless && DubFormat.flac.fileSuffix == ".flac",
              "R PROJECTS: DUB must offer every format, FLAC included")
        let rate = 48_000.0, n = 4_800
        let wav = folder.appendingPathComponent("tone.wav"), flac = folder.appendingPathComponent("tone.flac")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
           let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
           let ch = buf.floatChannelData {
            buf.frameLength = AVAudioFrameCount(n)
            for i in 0..<n {
                let v = 0.5 * Float(sin(2 * Double.pi * 1_000 * Double(i) / rate))
                ch[0][i] = v; ch[1][i] = v
            }
            do {
                let out = try AVAudioFile(forWriting: wav, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                                                                     AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
                try out.write(from: buf)
            } catch { check(false, "R PROJECTS: could not write the test WAV (\(error.localizedDescription))") }
            do {
                let url = try DubEncoder.encode(wav: wav, to: flac, format: .flac)
                let back = try readBack(url)
                check(abs(back.frames - Int64(n)) <= 2 && abs(back.peak - 0.5) < 0.01,
                      "R PROJECTS: a FLAC dub must read back with the mix's length and level")
            } catch { check(false, "R PROJECTS: FLAC dub failed (\(error.localizedDescription))") }
        }
    }
}
