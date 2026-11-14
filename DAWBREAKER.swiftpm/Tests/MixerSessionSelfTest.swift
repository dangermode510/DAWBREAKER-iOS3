// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the mixer's strips through a Session, R MIXER
//
// The strips the mixer builds from the project (`Session.mixerLayout`, Model/Session+Mixer.swift)
// change only where the edit was: a fader or pan move redraws no strip (those are live values
// the strip's leaves watch), selecting another track redraws the two strips whose selection
// changed, a rename or mute redraws one; the Alternate tabs split tracks and returns; building
// the strips of a 100-track project stays well inside a frame. The pure rules:
// Tests/MixerSelfTest.swift (also on Linux, tools/mixer/check.sh).

@MainActor extension SelfTest {
    static func mixerRegressions(_ check: (Bool, String) -> Void) {
        MixerSelfTest.run(check)
        // Live, from this session's use (Settings › General › Smoothness): no mixer frame may
        // take over 50 ms. Skipped until the mixer has been scrolled since the last reset.
        if let t = FrameWatchBox.current?.tally, t.shown[FrameArea.mixer.rawValue] > 0 {
            let n = t.stalls[FrameArea.mixer.rawValue]
            check(n == 0, String(format: "R MIXER STALL: %d mixer frames took over %.0f ms (longest %.0f ms) while it scrolled",
                                 n, FrameTally.stallMs, t.longestMs[FrameArea.mixer.rawValue]))
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MIXER-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        s.addTrack(kind: .audio)
        s.addTrack(kind: .midi)
        let ids = s.project.mixerTracks.map(\.id)
        guard ids.count >= 2 else { check(false, "R MIXER: could not add the test tracks"); return }
        func strips() -> [MixerStripState] { s.mixerLayout(.all).strips }

        s.select(ids[0])
        var before = strips()
        s.setFader(ids[0], decibels: -12)
        s.setPan(ids[0], 0.5)
        check(MixerModel.redrawn(from: before, to: strips()) == 0, "R MIXER: a fader or pan move must redraw no strip")
        before = strips()
        s.select(ids[1])
        check(MixerModel.redrawn(from: before, to: strips()) == 2, "R MIXER: selecting another track must redraw only the two strips whose selection changed")
        before = strips()
        s.rename(ids[1], "MIXER TEST")
        check(MixerModel.redrawn(from: before, to: strips()) == 1, "R MIXER: renaming a track must redraw only its strip")
        before = strips()
        s.setMute(ids[0], true)
        check(MixerModel.redrawn(from: before, to: strips()) == 1, "R MIXER: muting a track must redraw only its strip")
        before = strips()
        s.setConsoleOpen(true, tracks: [ids[0]])
        check(MixerModel.redrawn(from: before, to: strips()) == 1 && s.project.track(ids[0])?.consoleOpen == true
              && s.project.track(ids[1])?.consoleOpen == nil,
              "R MIXER: folding or opening one strip's Console E must change and redraw only that strip")
        let folded = s.project.track(ids[0])
        let back = folded.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode(Track.self, from: $0) }
        let old = #"{"name":"OLD","kind":"audio"}"#.data(using: .utf8).flatMap { try? JSONDecoder().decode(Track.self, from: $0) }
        check(back?.consoleOpen == true && old != nil && old?.consoleOpen == nil,
              "R MIXER: each strip's Console E fold is saved with the song; older songs open with the mixer's default")

        // The console ON key: off, the strip carries no console section; switching it redraws
        // that strip only and nothing else.
        s.setConsoleOn(ids[0], true)
        before = strips()
        s.setConsoleOn(ids[0], false)
        check(MixerModel.redrawn(from: before, to: strips()) == 1 && strips().first { $0.id == ids[0] }?.consoleOn == false,
              "R MIXER CONSOLE: switching a strip's console off must drop its Console E section and redraw only that strip")
        before = strips()
        s.setConsoleOn(ids[0], true)
        check(MixerModel.redrawn(from: before, to: strips()) == 1 && strips().first { $0.id == ids[0] }?.consoleOn == true,
              "R MIXER CONSOLE: switching it back on must bring the section back on that strip only")

        let all = s.mixerLayout(.all), tracks = s.mixerLayout(.tracks), returns = s.mixerLayout(.returns)
        check(tracks.strips.count + returns.strips.count == all.strips.count && returns.strips.allSatisfy(\.isReturn)
              && tracks.strips.count == all.trackCount,
              "R MIXER: the Tracks and Returns tabs must split the Classic mixer's strips")

        // 100 tracks: building every strip must stay well inside one frame.
        for _ in 0..<98 { s.addTrack(kind: .audio) }
        let start = DispatchTime.now().uptimeNanoseconds
        let built = s.mixerLayout(.all)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        check(built.strips.count >= 100 && ms < 4, String(format: "R MIXER: the strips of a 100-track project must build in under 4 ms (took %.2f ms)", ms))
    }
}
