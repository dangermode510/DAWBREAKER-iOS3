// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: Q-Sampler's slices as a MIDI region (Functions › Slices to MIDI Region)
//
// The notes come from QSSliceMIDI (Engine/QuickSamplerDSP.swift): one per slice, where it starts
// in the sample. The region goes on the sampler's own track at the bar the playhead is in, so
// it plays the sample back as it was cut; move or reorder the notes to rearrange the loop.

extension Session {
    /// The track whose instrument is this Q-Sampler.
    func track(holding sampler: QuickSamplerInstance) -> UUID? {
        project.tracks.first { t in
            guard let id = t.instrument?.instanceID else { return false }
            return engine.stockInstance(for: id) === sampler
        }?.id
    }

    func slicesToMIDIRegion(_ sampler: QuickSamplerInstance) {
        guard let trackID = track(holding: sampler) else { flash("NO TRACK FOR THIS SAMPLER"); return }
        let notes = sampler.sliceNotes(songTempo: project.tempo)
        guard !notes.isEmpty else { flash("NO SLICES"); return }
        let start = (max(0, engine.publishedTransport.positionBeats) / beatsPerBar).rounded(.down) * beatsPerBar
        let end = notes.map { $0.startBeats + $0.lengthBeats }.max() ?? beatsPerBar
        let length = max(beatsPerBar, (end / beatsPerBar).rounded(.up) * beatsPerBar)
        let name = sampler.patch.sampleName.isEmpty ? "Slices" : sampler.patch.sampleName + " Slices"
        var r = Region(kind: .midi, name: name, startBeats: start, lengthBeats: length)
        r.notes = notes.map { MidiNote(pitch: $0.pitch, startBeats: $0.startBeats, lengthBeats: $0.lengthBeats, velocity: 100) }
        edit("Slices to MIDI Region") { $0.update(trackID) { $0.regions.append(r) } }
        selectedRegionID = r.id
        growSong(to: r.endBeats)
        flash("\(notes.count) SLICES → MIDI REGION AT BAR \(Int(start / beatsPerBar) + 1)")
    }
}
