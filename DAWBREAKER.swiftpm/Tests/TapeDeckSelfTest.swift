// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - Self-test: the PROJECTS deck's tape
//
// The VU needles' envelope measures the right levels per side, a span shorter than a window
// still reads, the tape fingerprint changes on an edit (not a rename), an empty song is a
// BLANK TAPE, and DUB's FLAC encodes a WAV that reads back with the same length and level.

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
        let audio = s.store.audioFolder
        var p = s.project
        let key = TapeDeck.fingerprint(of: p, audioFolder: audio)
        check(key == TapeDeck.fingerprint(of: p, audioFolder: audio), "R TAPE: an unchanged song must find its cached tape")
        p.name = "Renamed"
        check(key == TapeDeck.fingerprint(of: p, audioFolder: audio), "R TAPE: renaming a tape must not render it again")
        p.tempo += 1
        check(key != TapeDeck.fingerprint(of: p, audioFolder: audio), "R TAPE: an edited song must be rendered again")
        s.tapeDeck.threadCurrent()
        check(s.tapeDeck.status == .blank, "R TAPE: a song with no regions must be a BLANK TAPE, not a silent one")
        s.tapeDeck.play()
        check(!s.tapeDeck.playing && s.tapeDeck.message != nil, "R TAPE: Play on a blank tape must say so instead of running silently")

        // DUB formats.
        check(DubFormat.allCases.contains(.flac) && DubFormat.flac.isSupported && DubFormat.flac.fileSuffix == ".flac",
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
