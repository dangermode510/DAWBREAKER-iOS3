// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Copy a clip from one mixer strip to another
//
// In the mixer (both themes) a strip's clip tile can be held for a moment and dragged onto
// another strip's clip tile, including one that shows NO CLIP (UI/MixerClipDrag.swift). Letting
// go there puts a copy of the clip on that track, at the same place in the song; the original
// stays where it is. Audio clips go only onto audio tracks and MIDI clips only onto MIDI tracks.

/// The drop rule, apart from the UI (checked by the self-test, R MIXER CLIP COPY).
enum MixerClipDrop {
    /// A clip from a `source` track may land on a `target` track: same kind, audio or MIDI.
    static func accepts(source: TrackKind, target: TrackKind) -> Bool {
        source == target && (source == .audio || source == .midi)
    }

    /// What the target tile says while a clip is held over a track it can't go on.
    static func refusal(source: TrackKind) -> String {
        source == .midi ? "MIDI ONLY" : "AUDIO ONLY"
    }
}

extension Session {
    /// Puts a copy of `regionID` (on `fromTrack`) onto `toTrack` at the same start, with new
    /// IDs. One undo step. Returns false (and says why) when the tracks don't match.
    @discardableResult
    func copyClip(_ regionID: UUID, fromTrack: UUID, toTrack: UUID) -> Bool {
        guard fromTrack != toTrack,
              let src = project.track(fromTrack), var copy = src.region(regionID),
              let dst = project.track(toTrack) else { return false }
        guard dst.stackKind == nil, MixerClipDrop.accepts(source: src.kind, target: dst.kind) else {
            flash(src.kind == .midi ? "A MIDI CLIP CAN ONLY GO ON A MIDI TRACK" : "AN AUDIO CLIP CAN ONLY GO ON AN AUDIO TRACK")
            return false
        }
        copy.id = UUID()
        for i in copy.notes.indices { copy.notes[i].id = UUID() }; copy.renewMIDITakeNoteIDs()
        edit("Copy clip to track") { $0.update(toTrack) { $0.regions.append(copy) } }
        selectedRegionID = copy.id
        growSong(to: copy.endBeats)
        flash("COPIED \(copy.name.uppercased()) TO \(dst.name.uppercased())")
        return true
    }
}
