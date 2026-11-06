// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Library drops on the track headers
//
// Tyrone's zones (2026-11-04): the Library / Inspector on the left, the track headers in the
// middle, the arrangement on the right. What a Library drag does depends on where it lands:
//
//   Track headers ← a sound     a choice opens where it landed: Sample to Keyboard (a new
//                               track with Quick Sampler, the sound mapped from C1), Sequencer
//                               Stack (a new stack with it), Cancel.
//   Track headers ← sound(s), on the empty space below the tracks
//                               a new sequencer stack, no question (Model/Session+Sequencer.swift).
//   Track headers ← sound(s) or a folder, on a sequencer stack's main or row
//                               more rows in that stack.
//   Track headers ← instrument  a new track with that instrument (AUv3 or stock).
//   Track headers ← effect      onto the track under the finger, like a lane drop.
//   Track headers ← folder      a new audio track with the folder's sounds end to end.
//   Arrangement   ← a sound     the clip at the drop beat: on the audio track under the finger,
//                               or (empty space, a MIDI lane) on a new audio track
//                               (DragPayload.swift, `Session.drop`).

/// A sound dropped on the track headers, waiting for the person's choice.
struct SampleDropChoice: Identifiable {
    let id = UUID()
    let payload: DragPayload
    /// The header under the finger (nil = the empty space below the tracks).
    let trackID: UUID?
    /// Where it landed, in the headers area (the choice opens there).
    let point: CGPoint

    var name: String { payload.fileURL?.deletingPathExtension().lastPathComponent ?? "Sound" }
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
            if sequencerDrop(payload, onTrack: trackID) { return }
            if trackID == nil || payload.sounds.count > 1 {
                createSequencerStack(payload, atBeat: playheadBeats)
            } else {
                sampleDropChoice = SampleDropChoice(payload: payload, trackID: trackID, point: point)
            }
        case .folder:
            if sequencerDrop(payload, onTrack: trackID) { return }
            drop(payload, onTrack: nil, atBeat: 0)
        }
    }

    // MARK: Sample to Keyboard

    /// A new track with Quick Sampler as its instrument, the sound mapped from C1.
    @discardableResult
    func sampleToKeyboard(_ payload: DragPayload) -> UUID? {
        guard let url = payload.fileURL else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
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
        select(track.id)
        flash("\(name.uppercased()) → QUICK SAMPLER · \(QSPatch.noteName(QSPatch.defaultRootKey))")
        return track.id
    }
}
