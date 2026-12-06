// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

@MainActor extension SelfTest {
    static func midiRecordTargetRegressions(_ check: (Bool, String) -> Void) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MIDI-TARGET-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let session = Session(engine: AudioEngine(), store: ProjectStore(root: root))
        let first = session.addTrack(kind: .midi)
        let second = session.addTrack(kind: .midi)
        session.select(first)
        session.recordArmed = true
        session.midiTakeTrackID = first
        session.takeInProgress = true
        session.pushMIDITarget(reapply: false)
        session.select(second)
        check(session.engine.liveMIDITarget == first,
              "R MIDI RECORD TARGET: focus changes cannot redirect a running take's keyboard")
        session.takeInProgress = false
        session.recordArmed = false
        session.midiTakeTrackID = nil
        session.pushMIDITarget(reapply: false)
        check(session.engine.liveMIDITarget == second,
              "R MIDI RECORD TARGET: after the take, live keys follow the selected track")
    }
}
