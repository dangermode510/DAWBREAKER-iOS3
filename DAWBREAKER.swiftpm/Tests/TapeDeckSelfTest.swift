// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Self-test: the PROJECTS deck's tape
//
// The VU needles' envelope measures the right levels per side, a span shorter than a window
// still reads, the tape fingerprint changes on an edit (not a rename), an empty song is a
// BLANK TAPE, and DUB's FLAC encodes a WAV that reads back with the same length and level.
// Deleting a project (swipe to delete) removes its file, autosave and cached tapes; deleting the
// open one ejects the deck and opens the newest other project, or a new Untitled after the last.

@MainActor extension SelfTest {
    static func tapeDeckRegressions(_ check: (Bool, String) -> Void) {
        // Envelope: left a half-scale sine, right silent.
        let rate = 48_000.0, n = 4_800
        var left = [Float](repeating: 0, count: n), right = [Float](repeating: 0, count: n)
        for i in 0..<n { left[i] = 0.5 * Float(sin(2 * Double.pi * 1_000 * Double(i) / rate)) }
        var env = TapeEnvelope(sampleRate: rate)
        left.withUnsafeBufferPointer { l in right.withUnsafeBufferPointer { r in
            env.add(left: l.baseAddress!, right: r.baseAddress!, count: n)
        } }
        env.finish()
        check(env.frames == Int64(n) && env.windowCount == (n + TapeEnvelope.window - 1) / TapeEnvelope.window,
              "R TAPE: the envelope must cover every frame of the tape")
        let all = env.telemetry(fromFrame: 0, toFrame: Int64(n))
        check(abs(all.peakLeft - 0.5) < 0.01 && all.peakRight == 0, "R TAPE: the L needle must read the left peak, R the right")
        check(abs(all.rmsLeft - Float(0.5 / 2.0.squareRoot())) < 0.01 && all.rmsRight == 0,
              "R TAPE: the VU's RMS must be the sine's RMS on its own side")
        let tiny = env.telemetry(fromFrame: 1_000, toFrame: 1_001)
        check(tiny.sampleCount > 0 && tiny.peakLeft > 0.3, "R TAPE: a display tick shorter than a window must still read the signal")
        check(env.telemetry(fromFrame: Int64(n) + 10, toFrame: Int64(n) + 20).sampleCount == 0,
              "R TAPE: past the end of the tape the needles must read silence")
        let meter = ChannelMeter()
        for _ in 0..<30 { meter.apply(all, dt: 1.0 / 60, fresh: true) }
        check(meter.vuLeftDecibels > -12 && meter.vuRightDecibels < -80, "R TAPE: the deck's VU needles must follow the tape, each on its own side")

        // Fingerprint and BLANK TAPE, on a throw-away session.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-TAPE-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        s.tapeDeck.tapesFolder = folder.appendingPathComponent("Tapes", isDirectory: true)
        let audio: (AudioClip) -> URL = { s.clipFileURL($0) }
        var p = s.project
        let key = TapeDeck.fingerprint(of: p, file: audio)
        check(key == TapeDeck.fingerprint(of: p, file: audio), "R TAPE: an unchanged song must find its cached tape")
        p.name = "Renamed"
        check(key == TapeDeck.fingerprint(of: p, file: audio), "R TAPE: renaming a tape must not render it again")
        p.tempo += 1
        check(key != TapeDeck.fingerprint(of: p, file: audio), "R TAPE: an edited song must be rendered again")
        s.tapeDeck.threadCurrent()
        check(s.tapeDeck.status == .blank, "R TAPE: a song with no regions must be a BLANK TAPE, not a silent one")
        s.tapeDeck.play()
        check(!s.tapeDeck.playing && s.tapeDeck.message != nil, "R TAPE: Play on a blank tape must say so instead of running silently")

        // Deleting projects.
        func make(_ name: String) -> (url: URL, id: UUID) {
            s.newProject(); s.renameProject(name); s.save()
            return (s.store.url(for: s.project), s.project.id)
        }
        let fm = FileManager.default
        let a = make("Delete A"), b = make("Delete B"), c = make("Delete C")
        // Picking a tape only reads its file: the open song stays open, nothing of the picked one loads.
        s.tapeDeck.select(b.url, thread: false)
        check(s.project.id == c.id && s.tapeDeck.song?.id == b.id && s.tapeDeck.projectURL?.standardizedFileURL == b.url.standardizedFileURL,
              "R TAPE: tapping a tape must put it on the deck without opening it")
        var opened = false
        s.tapeDeck.openSong(b.url) { opened = true }
        check(opened && s.project.id == b.id, "R TAPE: OPEN PROJECT must open the song on the deck")
        s.tapeDeck.openSong(c.url) { }
        try? fm.createDirectory(at: s.tapeDeck.tapesFolder, withIntermediateDirectories: true)
        try? fm.createDirectory(at: s.store.autosaveFolder, withIntermediateDirectories: true)
        let cTape = s.tapeDeck.tapesFolder.appendingPathComponent("\(c.id.uuidString)-abc.wav")
        let cAuto = s.store.autosaveFolder.appendingPathComponent("\(c.id.uuidString).dawbreaker")
        fm.createFile(atPath: cTape.path, contents: Data([0]))
        fm.createFile(atPath: cAuto.path, contents: Data([0]))
        let aTape = s.tapeDeck.tapesFolder.appendingPathComponent("\(a.id.uuidString)-abc.wav")
        fm.createFile(atPath: aTape.path, contents: Data([0]))
        // A closed project: its file and tape go, the open project stays.
        s.deleteProject(at: a.url)
        check(!fm.fileExists(atPath: a.url.path) && !fm.fileExists(atPath: aTape.path),
              "R TAPE: deleting a project must remove its file and its cached tape")
        check(s.project.id == c.id, "R TAPE: deleting a closed project must leave the open one open")
        // The open project (on the deck): ejected, file + autosave + tape gone, the newest other opens.
        let after = s.deleteProject(at: c.url)
        check(!fm.fileExists(atPath: c.url.path) && !fm.fileExists(atPath: cTape.path) && !fm.fileExists(atPath: cAuto.path),
              "R TAPE: deleting the open project must remove its file, its autosave and its tape")
        check(s.project.id == b.id && after.standardizedFileURL == b.url.standardizedFileURL,
              "R TAPE: deleting the open project must open the newest other project")
        check(s.tapeDeck.status == .unloaded && s.tapeDeck.projectURL == nil,
              "R TAPE: deleting the tape on the deck must eject it")
        // The last project: a new empty Untitled is made and saved.
        s.deleteProject(at: b.url)
        check(!fm.fileExists(atPath: b.url.path) && s.project.name == "Untitled" && s.project.tracks.isEmpty
              && s.store.listProjects().count == 1,
              "R TAPE: deleting the last project must leave one new Untitled project")

        // DUB formats.
        check(DubFormat.more.contains(.flac) && DubFormat.flac.isLossless && DubFormat.flac.fileSuffix == ".flac",
              "R TAPE: DUB must offer FLAC")
        let wav = folder.appendingPathComponent("tone.wav"), flac = folder.appendingPathComponent("tone.flac")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
           let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)),
           let ch = buf.floatChannelData {
            buf.frameLength = AVAudioFrameCount(n)
            for i in 0..<n { ch[0][i] = left[i]; ch[1][i] = left[i] }
            do {
                let out = try AVAudioFile(forWriting: wav, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
                                                                     AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
                try out.write(from: buf)
            } catch { check(false, "R TAPE: could not write the test WAV (\(error.localizedDescription))") }
            do {
                let url = try DubEncoder.encode(wav: wav, to: flac, format: .flac)
                let back = try TapeEnvelope.measure(url)
                check(abs(back.frames - Int64(n)) <= 2 && abs(back.telemetry(fromFrame: 0, toFrame: back.frames).peakLeft - 0.5) < 0.01,
                      "R TAPE: a FLAC dub must read back with the tape's length and level")
            } catch { check(false, "R TAPE: FLAC dub failed (\(error.localizedDescription))") }
        }
    }
}
