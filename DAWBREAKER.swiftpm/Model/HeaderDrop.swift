// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Library drops on the track headers
//
// Tyrone's zones: the Library / Inspector on the left, the track headers in the middle, the
// arrangement on the right. What a Library drag does depends on where it lands:
//
//   Track headers ← sound(s)    loaded as audio, like usual (Tyrone, 2026-11-06): onto the audio
//                               track under the finger at the playhead, else a new audio track.
//                               No menu, no sequencer.
//   Track headers ← instrument  a new track with that instrument (AUv3 or stock).
//   Track headers ← effect      onto the track under the finger, like a lane drop.
//   Track headers ← folder      a new audio track with the folder's sounds end to end.
//   Arrangement   ← a sound     the clip at the drop beat: on the audio track under the finger,
//                               or (empty space, a MIDI lane) on a new audio track
//                               (DragPayload.swift, `Session.drop`).
//
// Once a sound is in, its region menu and its track's menu offer Create Sequencer Stack and
// Sample to Keyboard (Model/Session+Sequencer.swift).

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
            drop(payload, onTrack: trackID, atBeat: playheadBeats)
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
        select(track.id)
        flash("\(name.uppercased()) → QUICK SAMPLER · \(QSPatch.noteName(QSPatch.defaultRootKey))")
        return track.id
    }
}
