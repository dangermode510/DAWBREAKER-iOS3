// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import AVFoundation

// MARK: - Self-test: the Library preview and drops wait for sounds off the main thread, R FILE LOADING
//
// Build 30 was killed by the watchdog: tapping a sound opened it with AVAudioPlayer on the main
// thread while iCloud was still fetching it. Now `SamplePreview.select` opens nothing on the
// main thread (it returns LOADING at once), a newer tap or closing the Library cancels the load,
// the player is made by `openPlayer` in the background, and a drop whose sounds couldn't all
// come down carries on with the ones that did. The pure rules: Tests/FileLoadingSelfTest.swift.

@MainActor extension SelfTest {
    static func fileLoadingRegressions(_ check: (Bool, String) -> Void) {
        FileLoadingSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-FILELOAD-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let wav = folder.appendingPathComponent("Kick.wav")
        let rate = 44_100.0
        if let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
           let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410), let ch = buf.floatChannelData {
            buf.frameLength = 4_410
            for i in 0..<4_410 { ch[0][i] = Float(sin(Double(i) * 0.05)) * 0.5 }
            if let out = try? AVAudioFile(forWriting: wav, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                                                                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]) {
                try? out.write(from: buf)
            }
        }

        // A tap returns at once: no player yet, LOADING, the sound selected.
        let preview = SamplePreview()
        preview.select(wav, scope: nil)
        check(preview.fileURL == wav && preview.phase == .loading && preview.duration == 0 && !preview.isPlaying,
              "R FILE LOADING: tapping a sound must return at once (LOADING, nothing opened on the main thread)")
        check(SamplePreviewPanel.note(.loading) == "LOADING…" && SamplePreviewPanel.note(.downloading) == "DOWNLOADING FROM ICLOUD…"
              && SamplePreviewPanel.note(.ready) == nil && SamplePreviewPanel.rowIcon(.downloading, playing: false) == "icloud.and.arrow.down",
              "R FILE LOADING: the preview must say LOADING / DOWNLOADING in its time line and on the row")
        // Tapping the same sound while it loads doesn't start a second load.
        preview.select(wav, scope: nil)
        check(preview.phase == .loading, "R FILE LOADING: a second tap on a loading sound must not restart it")
        // A newer tap wins; closing the Library cancels.
        let other = folder.appendingPathComponent("Snare.wav")
        preview.select(other, scope: nil)
        check(preview.fileURL == other && preview.phase == .loading, "R FILE LOADING: a newer tap must replace the sound still loading")
        preview.unload()
        check(preview.fileURL == nil && preview.phase == .idle, "R FILE LOADING: closing the Library must cancel the load")

        // The background half: the player opens and the load lands.
        let opened = SamplePreview.openPlayer(wav)
        if case .success(let p) = opened {
            check(abs(p.duration - 0.1) < 0.01, "R FILE LOADING: the preview player must open the sound (0.1 s)")
        } else { check(false, "R FILE LOADING: the preview player must open a readable WAV") }
        check((try? SamplePreview.openPlayer(other).get()) == nil, "R FILE LOADING: a missing file must fail, not hang")
        let landing = SamplePreview()
        landing.select(wav, scope: nil)
        landing.finishLoad(.failure(.timedOut))
        check(landing.phase == .failed("STILL DOWNLOADING — TAP AGAIN IN A MOMENT") && !landing.isBusy,
              "R FILE LOADING: a download that takes too long must say so and let the sound be tapped again")
        landing.unload()

        // Drops keep the sounds that came down.
        let a = folder.appendingPathComponent("A.wav"), b = folder.appendingPathComponent("B.wav"), c = folder.appendingPathComponent("C.wav")
        let drop = DragPayload(kind: .folder, fileURL: folder)
        let kept = DragPayload.keeping([a, c], of: drop, wanted: 3)
        check(kept.kind == .sample && kept.sounds == [a, c] && kept.fileURL == a,
              "R FILE LOADING: a folder drop that lost a sound must carry on with the ones that came down")
        check(DragPayload.keeping([a, b, c], of: drop, wanted: 3).kind == .folder,
              "R FILE LOADING: a drop whose sounds all came down must arrive unchanged")
        let picked = DragPayload(kind: .sample, fileURL: b, fileURLs: [a, b, c])
        let pickedKept = DragPayload.keeping([b, c], of: picked, wanted: 3)
        check(pickedKept.fileURL == b && pickedKept.sounds == [b, c], "R FILE LOADING: picked sounds keep the one under the finger when it came down")
    }
}
