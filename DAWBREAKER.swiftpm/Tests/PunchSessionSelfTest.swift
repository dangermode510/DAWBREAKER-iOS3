// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Label Punch through a Session and the MIDI player, R PUNCH
//
// The Cycle key's menu › Label Punch turns punch on and off (one undo step, the cycle left as
// it was); the red locators snap, keep their order and are saved with the project (older
// projects open with punch off); live MIDI is kept only between the locators and a held note
// ends at punch out; each later audio pass is packed with the first into a take folder.
// The pure rules: Tests/PunchSelfTest.swift (also on Linux).

@MainActor extension SelfTest {
    static func punchRegressions(_ check: (Bool, String) -> Void) {
        PunchSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-PUNCH-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder.appendingPathComponent("Projects", isDirectory: true)))
        s.edit("Punch setup") { $0.transport.loopEnabled = true; $0.transport.loopStartBeats = 0; $0.transport.loopEndBeats = 16 }
        let cycleBefore = (s.project.transport.loopEnabled, s.project.transport.loopStartBeats, s.project.transport.loopEndBeats)

        // Label Punch on / off, undo.
        check(!s.punchOn, "R PUNCH: a new project must start with Label Punch off")
        s.togglePunch()
        check(s.punchOn, "R PUNCH: Label Punch must turn punch on")
        let tr = s.project.transport
        check((tr.loopEnabled, tr.loopStartBeats, tr.loopEndBeats) == cycleBefore, "R PUNCH: turning Label Punch on must leave the cycle exactly as it was")
        check(tr.punchInBeats == PunchRange.defaultIn && tr.punchOutBeats == PunchRange.defaultOut, "R PUNCH: the locators must start at bar 2 – bar 4")
        check(RulerView.height(punch: true) == RulerView.baseHeight + PunchRulerView.height && RulerView.height(punch: false) == RulerView.baseHeight,
              "R PUNCH: the ruler column must grow by the punch ruler (its own row under the bar ruler, nothing drawn over the cycle or bar numbers)")
        check(PunchRulerView.grabSlop == CGFloat(CycleRange.grabSlop) && PunchRulerView.height == RulerView.cycleRowHeight,
              "R PUNCH: the punch band must take presses as far from its ends as the cycle band does and its row must be the cycle row's height (the same band)")
        s.undo()
        check(!s.punchOn, "R PUNCH: undo must turn Label Punch back off")
        s.togglePunch()

        // Dragging the locators: live steps, then one committed range; snapped, in order; cycle untouched.
        s.setPunchRange(punchIn: 8.1, punchOut: 20, commit: false)
        s.setPunchRange(punchIn: 8.1, punchOut: 21.9, commit: true)
        let snap = s.arrangementSnapBeats
        check(abs(s.project.transport.punchInBeats - (8.1 / snap).rounded() * snap) < 1e-9 && abs(s.project.transport.punchOutBeats - (21.9 / snap).rounded() * snap) < 1e-9,
              "R PUNCH: dragged locators must snap to the arrangement's snap (got \(s.project.transport.punchInBeats) – \(s.project.transport.punchOutBeats))")
        check(s.project.transport.loopStartBeats == 0 && s.project.transport.loopEndBeats == 16, "R PUNCH: moving the punch locators must not move the cycle")
        // Like the cycle: the band is drawn under the finger, the range lands on the snap.
        s.setPunchRange(punchIn: 8, punchOut: 16, commit: false, snapped: true, shown: LocatorSpan(start: 8.37, end: 16.37))
        check(s.loopDrag.punch == LocatorSpan(start: 8, end: 16) && s.loopDrag.punchShown == LocatorSpan(start: 8.37, end: 16.37),
              "R PUNCH: a live punch drag must land on the snap while the band follows the finger")
        s.restorePunch()
        check(s.loopDrag.punch == nil && s.loopDrag.punchShown == nil, "R PUNCH: a punch press taken back must leave nothing live")
        s.setPunchRange(punchIn: 12, punchOut: 4, commit: true)
        check(s.project.transport.punchInBeats == 4 && s.project.transport.punchOutBeats == 12, "R PUNCH: locators dragged past each other must stay in order")
        check(s.punchLabel == "PUNCH 2.1 – 4.1", "R PUNCH: the readout must name the locators' bars (got \(s.punchLabel))")
        check(s.punchPosition(4) == "2.1" && s.punchPosition(14) == "4.3" && s.punchPosition(0) == "1.1",
              "R PUNCH: the locator tabs must read bar.beat (got \(s.punchPosition(4)), \(s.punchPosition(14)))")

        // Run-Up: one undo step each, only the offered choices.
        check(s.project.transport.punchRunUpBars == PunchRunUp.defaultBars, "R PUNCH: Run-Up must start at \(PunchRunUp.defaultBars) bars")
        s.setPunchRunUp(bars: 4)
        check(s.project.transport.punchRunUpBars == 4, "R PUNCH: Run-Up must take 4 bars")
        s.undo()
        check(s.project.transport.punchRunUpBars == PunchRunUp.defaultBars, "R PUNCH: undo must put Run-Up back")
        s.setPunchRunUp(bars: 3)
        check(s.project.transport.punchRunUpBars == PunchRunUp.defaultBars, "R PUNCH: a Run-Up that is not offered must be ignored")
        s.setPunchRunUp(bars: 0)
        check(s.project.transport.punchRunUpBars == 0, "R PUNCH: Run-Up From Playhead must be kept")
        s.setPunchRunUp(bars: 1)

        // Punch In / Out at the playhead (stopped at song start here): punch in moves to the
        // playhead and the range stays at least the snap long; punch out after it.
        s.setPunchRange(punchIn: 4, punchOut: 12, commit: true)
        s.setPunchInAtPlayhead()
        let atIn = s.project.transport
        check(atIn.punchInBeats == max(0, s.engine.publishedTransport.positionBeats).rounded(.down) && atIn.punchOutBeats == 12,
              "R PUNCH: Punch In at Playhead must move only punch in (got \(atIn.punchInBeats) – \(atIn.punchOutBeats))")
        s.setPunchOutAtPlayhead()
        let atOut = s.project.transport
        check(atOut.punchOutBeats > atOut.punchInBeats && atOut.punchOutBeats - atOut.punchInBeats >= PunchRange.minimumBeats - 1e-9,
              "R PUNCH: Punch Out at Playhead must keep the range in order and at least the shortest length (got \(atOut.punchInBeats) – \(atOut.punchOutBeats))")
        s.setPunchRange(punchIn: 4, punchOut: 12, commit: true)

        // Saved with the project; projects from before Label Punch open with it off.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.transport == s.project.transport, "R PUNCH: Label Punch and its locators must be saved with the project")
        } else { check(false, "R PUNCH: a project with Label Punch must save and open") }
        let old = #"{"loopEnabled":true,"loopStartBeats":8,"loopEndBeats":24}"#.data(using: .utf8)!
        if let t = try? JSONDecoder().decode(TransportState.self, from: old) {
            check(!t.punchEnabled && t.loopStartBeats == 8 && t.loopEndBeats == 24 && t.punchOutBeats > t.punchInBeats
                  && t.punchRunUpBars == PunchRunUp.defaultBars,
                  "R PUNCH: an older project must open with its cycle and Label Punch off")
        } else { check(false, "R PUNCH: an older project's transport must still open") }
        let badRunUp = #"{"punchEnabled":true,"punchRunUpBars":7}"#.data(using: .utf8)!
        check((try? JSONDecoder().decode(TransportState.self, from: badRunUp))?.punchRunUpBars == PunchRunUp.defaultBars,
              "R PUNCH: a Run-Up that is not offered must open as the default")

        // The engine takes the locators with the cycle (one message) and keeps playing / cycling.
        s.engine.apply(s.project)

        // Live MIDI on the player: only notes that start between the locators are kept, and a
        // note still held at punch out ends there.
        do {
            let out = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
            let inbox = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
            defer { out.deallocate(); inbox.deallocate() }
            let frames = 480        // 0.02 beat at 120 BPM / 48 kHz
            var host = HostTiming(tempo: 120, beat: 2, playing: true, recording: true, sampleRate: 48000, valid: true, recordFromBeat: 0)
            host.punchInBeat = 4; host.punchOutBeat = 8
            let p = MidiTrackPlayer()
            inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 60, b2: 100)
            let n0 = p.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
            var kept: [(Double, UInt8, UInt8)] = []
            p.recordRing.drain { kept.append(($0.beat, $0.status & 0xF0, $0.data1)) }
            check(kept.isEmpty && (0..<n0).contains { out[$0].b0 & 0xF0 == 0x90 }, "R PUNCH: a note before punch in must be heard but not recorded")
            inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x80, b1: 60, b2: 0)
            host.beat = 3
            _ = p.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
            p.recordRing.drain { kept.append(($0.beat, $0.status & 0xF0, $0.data1)) }
            check(kept.isEmpty, "R PUNCH: the note-off of a note never recorded must not be recorded")
            inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 64, b2: 90)
            host.beat = 5
            _ = p.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
            host.beat = 7.99
            _ = p.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 0, out: out, capacity: 64)
            p.recordRing.drain { kept.append(($0.beat, $0.status & 0xF0, $0.data1)) }
            check(kept.count == 2 && kept[0].0 == 5 && kept[0].1 == 0x90 && kept[1].0 == 8 && kept[1].1 == 0x80 && kept[1].2 == 64,
                  "R PUNCH: a note inside the range must be recorded and, still held, end at punch out (got \(kept))")
            inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x80, b1: 64, b2: 0)
            host.beat = 9
            _ = p.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
            inbox[0] = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: 67, b2: 90)
            _ = p.process(frames: frames, host: host, plan: .empty, incoming: inbox, incomingCount: 1, out: out, capacity: 64)
            var after = 0
            p.recordRing.drain { _ in after += 1 }
            check(after == 0, "R PUNCH: nothing played after punch out may be recorded (got \(after) events)")
        }

        // Audio passes over a cycle: the second pass is packed with the first into a take folder.
        let clipA = UUID(), clipB = UUID()
        let first = Region(kind: .audio, name: "TAKE 1", startBeats: 4, lengthBeats: 8, audioClipID: clipA)
        let second = Region(kind: .audio, name: "TAKE 2", startBeats: 4, lengthBeats: 8, audioClipID: clipB)
        let f = Region.takeFolder(packing: [first, second])
        check(f.takes.count == 2 && f.activeTake == 1 && f.audioClipID == clipB && f.startBeats == 4 && f.lengthBeats == 8,
              "R PUNCH: a second punch pass must become take 2 of a folder over the punch range, and play")
        let g = Region.takeFolder(packing: [f, Region(kind: .audio, name: "TAKE 3", startBeats: 4, lengthBeats: 8, audioClipID: UUID())])
        check(g.takes.count == 3 && g.activeTake == 2, "R PUNCH: a third pass must add take 3 to the same folder")
    }
}
