// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Library drops on the track headers
//
// the zones (2026-11-04, and his screen recording of Logic, 2026-11-06): the Library on
// the left, the track headers (the Tracks area) in the middle, the arrangement on the right.
// They are separate areas:
//
//   Track headers ← sound(s)    "Create new track with…" opens where they landed: Quick Sampler
//                               (one sound: a new track with it mapped from C1), Sequencer Stack
//                               (a new stack, one Quick Sampler track per sound, the Step
//                               Sequencer; Model/Session+BeatSequencer.swift), Add to SEQ n (on a
//                               sequencer stack's main or row: more rows), Cancel. Nothing
//                               happens until one is picked.
//   Track headers ← instrument  a new track with that instrument (AUv3 or stock).
//   Track headers ← effect      onto the track under the finger, like a lane drop.
//   Track headers ← folder      a new audio track with the folder's sounds end to end.
//   Arrangement   ← sound(s)    loaded as audio, never a menu or the sequencer: the clip at the
//                               drop beat on the audio track under the finger, or (empty space,
//                               a MIDI lane) on a new audio track (DragPayload.swift, `Session.drop`).

/// A sound dropped on the track headers, waiting for the person's choice.
struct SampleDropChoice: Identifiable {
    let id = UUID()
    let payload: DragPayload
    /// The header under the finger (nil = the empty space below the tracks).
    let trackID: UUID?
    /// Where it landed, in the headers area (the choice opens there).
    let point: CGPoint

    var name: String {
        let n = payload.sounds.count
        if n > 1 { return "\(n) sounds" }
        return payload.fileURL?.deletingPathExtension().lastPathComponent ?? "Sound"
    }
}

extension Session {
    /// A Library payload dropped on the track headers.
    func headerDrop(_ payload: DragPayload, onTrack trackID: UUID?, at point: CGPoint) {
        switch payload.kind {
        case .plugin:
            guard let source = payload.source, let kind = payload.pluginKind else { return }
            if kind == .instrument {
                addInstrumentTrack(source)
                flash("\(source.displayName.uppercased()) → NEW TRACK")
            } else if let trackID {
                drop(payload, onTrack: trackID, atBeat: 0)
            } else {
                flash("DROP EFFECTS ON A TRACK")
            }
        case .sample:
            guard payload.fileURL != nil else { return }
            sampleDropChoice = SampleDropChoice(payload: payload, trackID: trackID, point: point)
        case .folder:
            drop(payload, onTrack: nil, atBeat: 0)
        }
    }

    // MARK: Sample to Keyboard

    /// A new track with Quick Sampler as its instrument, the sound mapped from C1.
    @discardableResult
    func sampleToKeyboard(_ payload: DragPayload, name given: String? = nil) -> UUID? {
        guard let url = payload.fileURL else { return nil }
        let name = given ?? url.deletingPathExtension().lastPathComponent
        guard let file = payload.withScope({ QuickSamplerHost.importFile(url) }) else {
            flash("COULDN'T READ \(url.lastPathComponent.uppercased())")
            return nil
        }
        var slot = InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
        slot.auState = QuickSamplerStock.encode(QuickSamplerHost.patch(fileName: file, sampleName: name))
        var track = Track(name: name.uppercased(), kind: .midi)
        track.color = .green
        track.instrument = slot
        edit("Sample to Keyboard") { $0.tracks.append(track) }
        focusTrack(track.id)
        flash("\(name.uppercased()) → QUICK SAMPLER · \(QSPatch.noteName(QSPatch.defaultRootKey))")
        return track.id
    }
}
