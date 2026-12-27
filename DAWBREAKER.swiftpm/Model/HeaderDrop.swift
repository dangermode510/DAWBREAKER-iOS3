// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Library drops on the track headers
//
// the zones (2026-11-04, 2026-11-06): the Library on
// the left, the track headers (the Tracks area) in the middle, the arrangement on the right.
// They are separate areas:
//
//   Track headers ← sound(s)    "Create new track with…" opens where they landed: Q-Sampler
//                               (one sound: a new track with it mapped from C3), Sequencer Stack
//                               (a new stack, one Q-Sampler track per sound, the Step
//                               Sequencer; Model/Session+BeatSequencer.swift), Add to SEQ n (on a
//                               sequencer stack's main or row: more rows), Replace Sound (one
//                               sound on a Q-Sampler track that is not a sequencer lane: its
//                               sample swapped, clips and settings kept), Cancel. Nothing happens
//                               until one is picked. A sound never replaces any other instrument.
//   Lane header   ← one sound   a sequencer lane's header (a drum-machine pad): the
//                               lane plays the sound at once, its pattern kept (no menu).
//   Track headers ← instrument  on a MIDI track (not a sequencer lane): replaces its instrument,
//                               Q-Sampler or AUv3 or stock, keeping its clips. Elsewhere (an
//                               audio track, a stack main, below the tracks): a new track with it.
//   Track headers ← effect      onto the track under the finger, like a lane drop.
//   Track headers ← folder      a new audio track with the folder's sounds end to end.
//   Track headers ← MIDI file   Import Tempo / Match Project Tempo at the header, the clip(s) at
//                               the playhead on that track or new ones (Model/Session+MIDIFileDrop.swift).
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
            if kind == .instrument, let t = trackID.flatMap({ project.track($0) }), takesInstrumentDrop(t) {
                setInstrument(source, channelID: t.id)
                focusTrack(t.id)
                flash("\(source.displayName.uppercased()) → \(t.name.uppercased())")
            } else if kind == .instrument {
                addInstrumentTrack(source)
                flash("\(source.displayName.uppercased()) → NEW TRACK")
            } else if let trackID {
                drop(payload, onTrack: trackID, atBeat: 0)
            } else {
                flash("DROP EFFECTS ON A TRACK")
            }
        case .sample:
            guard payload.fileURL != nil else { return }
            if payload.sounds.count <= 1, let id = trackID, project.isSequencerRow(id) {
                if replaceSequencerSound(payload, rowID: id) { focusTrack(id) }
                return
            }
            sampleDropChoice = SampleDropChoice(payload: payload, trackID: trackID, point: point)
        case .folder:
            drop(payload, onTrack: nil, atBeat: 0)
        case .midiFile:
            // A MIDI file: the tempo choice opens at the header, the clip lands at the playhead.
            drop(payload, onTrack: trackID, atBeat: snapBeat(playheadBeats), point: point, place: .headers)
        }
    }

    /// A track whose instrument a Library instrument dropped on its header replaces: MIDI tracks,
    /// except sequencer lanes (they stay Q-Sampler).
    func takesInstrumentDrop(_ t: Track) -> Bool {
        t.kind == .midi && !project.isSequencerRow(t.id)
    }

    /// The track under a header drop when its sound can be swapped (Replace Sound): a Quick
    /// Sampler track that is not a sequencer lane.
    func quickSamplerTrack(_ id: UUID?) -> Track? {
        guard let t = id.flatMap({ project.track($0) }), takesInstrumentDrop(t),
              t.instrument?.source == .internalModule(typeID: QuickSamplerStock.typeID) else { return nil }
        return t
    }

    /// A Library / Files sound taken in for a sampler (referenced or copied, QuickSamplerHost.importFile:
    /// file name, sound name), or nil after telling the person it couldn't be read.
    func importedSound(_ payload: DragPayload, url: URL? = nil) -> (file: String, name: String)? {
        let picked = payload.withScope { () -> (file: String, name: String)? in
            guard let u = url ?? payload.soundFiles().first, let file = QuickSamplerHost.importFile(u, scope: payload.scopeBookmark) else { return nil }
            return (file, u.deletingPathExtension().lastPathComponent)
        }
        if picked == nil { flash("COULDN'T READ \(url?.lastPathComponent.uppercased() ?? "THAT SOUND")") }
        return picked
    }

    /// Replace Sound: the Q-Sampler on `trackID` plays this sound instead, mapped from C3. Its
    /// other settings, automation and the track's clips stay. One undo step.
    @discardableResult
    func replaceQuickSamplerSound(_ payload: DragPayload, trackID: UUID) -> Bool {
        guard let t = quickSamplerTrack(trackID), let picked = importedSound(payload) else { return false }
        var patch = QuickSamplerStock.patch(from: t.instrument?.auState)
        patch.takeSample(fileName: picked.file, name: picked.name)
        if let url = payload.fileURL {
            patch.masterPitchDrum = MasterPitchRules.importedDrumClassification(url, scope: payload.scopeBookmark)
        }
        edit("Sound \(picked.name.uppercased()) on \(t.name)") { p in
            p.update(trackID) { $0.instrument?.auState = QuickSamplerStock.encode(patch) }
        }
        focusTrack(trackID)
        flash("\(picked.name.uppercased()) → \(t.name.uppercased()) · \(NoteName.of(NoteName.sampleRoot))")
        return true
    }

    // MARK: Sample to Keyboard

    /// A new track with Q-Sampler as its instrument, the sound mapped from C3.
    @discardableResult
    func sampleToKeyboard(_ payload: DragPayload, name given: String? = nil, masterPitchDrum: Bool? = nil,
                          masterPitchBaked: Int? = nil, noTranspose: Bool = false) -> UUID? {
        guard let url = payload.fileURL else { return nil }
        guard let file = importedSound(payload, url: url)?.file else { return nil }
        let name = given ?? url.deletingPathExtension().lastPathComponent
        var slot = InstrumentSlot(source: .internalModule(typeID: QuickSamplerStock.typeID))
        var patch = QuickSamplerHost.patch(fileName: file, sampleName: name)
        patch.masterPitchDrum = masterPitchDrum ?? MasterPitchRules.importedDrumClassification(url, scope: payload.scopeBookmark)
        patch.masterPitchBakedSemitones = masterPitchBaked
        slot.auState = QuickSamplerStock.encode(patch)
        var track = Track(name: name.uppercased(), kind: .midi)
        track.color = .green
        track.instrument = slot
        track.playback.noTranspose = noTranspose
        edit("Sample to Keyboard") { $0.tracks.append(track) }
        focusTrack(track.id)
        flash("\(name.uppercased()) → Q-SAMPLER · \(NoteName.of(NoteName.sampleRoot))")
        return track.id
    }
}
