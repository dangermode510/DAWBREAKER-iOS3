// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Region menu › Audio: Extract Notes, Extract Drums, Stem Separation
//
// Extract Notes and Extract Drums work on exactly what the region plays (from its trim offset,
// one pass of the clip, at most the region's length) and put a new MIDI track under the source
// track, lined up with the region, as one undoable edit:
//   Extract Notes     → a new MIDI track with one MIDI region of the detected notes.
//   Extract Drums     → a new MIDI track, GM drum notes (kick 36, snare 38, hats 42 / 46).
//   Stem Separation   → one new audio track per stem (Model/Session+AutoAnalysis.swift): the
//                       clip's whole file is split once and kept, each stem region a copy of the
//                       source region:
//                         All Stems              VOCALS, DRUMS, BASS, GUITAR, (PIANO), OTHER (source muted)
//                         Vocals + Instrumental  VOCALS and everything else (source muted)
//                         Vocals / Drums / Bass / Guitar / Piano / Other Instruments   that one stem;
//                                                the source keeps playing
//                       Muting is like Bounce in Place, so a full split plays instead of doubling.
// The work runs on a background queue; the region shows a progress bar ("NOTES 40 %") while it runs.
// Entry points other screens call (the Audio Editor's Functions menu): `extractNotes`,
// `extractDrums`, `separateStems`, each (regionID:trackID:).

extension Session {

    func extractNotes(regionID: UUID, trackID: UUID) { extract(.notes, regionID: regionID, trackID: trackID) }
    func extractDrums(regionID: UUID, trackID: UUID) { extract(.drums, regionID: regionID, trackID: trackID) }
    // `separateStems` (Model/Session+AutoAnalysis.swift) splits the clip's whole file once,
    // through the analysis cache, and copies the region for each stem.

    /// Region menu › Stem Separation: which stems become tracks.
    enum StemChoice: Equatable {
        case allStems, vocalsAndInstrumental
        case single(StemSeparator.Stem)

        /// Each output file: the stems summed into it. The AI model (`ai`) also has PIANO; the
        /// signal-processing splitter leaves piano in OTHER.
        func outputs(ai: Bool) -> [[StemSeparator.Stem]] {
            switch self {
            case .allStems:
                return ai ? [[.vocals], [.drums], [.bass], [.guitar], [.piano], [.other]] : [[.vocals], [.drums], [.bass], [.guitar], [.other]]
            case .vocalsAndInstrumental:
                return ai ? [[.vocals], [.drums, .bass, .guitar, .piano, .other]] : [[.vocals], [.drums, .bass, .guitar, .other]]
            case .single(.piano): return ai ? [[.piano]] : [[.other]]
            case .single(let s): return [[s]]
            }
        }
        /// Track / clip names, one per output.
        func names(ai: Bool) -> [String] {
            switch self {
            case .vocalsAndInstrumental: return ["VOCALS", "INSTRUMENTAL"]
            default: return outputs(ai: ai).map { $0[0].name }
            }
        }
        /// The signal-processing versions (what runs without the AI model).
        var outputs: [[StemSeparator.Stem]] { outputs(ai: false) }
        var names: [String] { names(ai: false) }
        /// The outputs add back up to the original, so it is muted (else it keeps playing).
        var mutesOriginal: Bool { self == .allStems || self == .vocalsAndInstrumental }
        /// Places VOCALS or INSTRUMENTAL, so the vocal model's pass that follows the split is waited
        /// for (else it runs later in the background, for the next time these stems are asked for).
        var usesVocalPass: Bool { self != .single(.drums) && self != .single(.bass) && self != .single(.guitar)
            && self != .single(.piano) && self != .single(.other) }
    }

    enum ExtractionKind: String {
        case notes = "NOTES", drums = "DRUMS", stems = "STEMS"
        /// What the progress bar on the clip says.
        var title: String {
            switch self {
            case .notes: return "MIDI EXTRACTION"
            case .drums: return "DRUM EXTRACTION"
            case .stems: return "STEM SEPARATION"
            }
        }
    }

    /// Extract Notes / Extract Drums.
    private func extract(_ kind: ExtractionKind, regionID: UUID, trackID: UUID) {
        guard let track = project.track(trackID), let region = track.region(regionID), let clip = audioClip(for: region) else {
            flash("PICK AN AUDIO REGION"); return
        }
        guard regionJobStatus[regionID] == nil else { flash("STILL WORKING ON \(region.name.uppercased())"); return }
        regionJobStatus[regionID] = "\(kind.title) 0 %"
        regionJobFraction[regionID] = 0

        let rate = engine.sampleRate
        let tempo = max(project.tempo, 1)
        let framesPerBeat = rate * 60 / tempo
        let buffer = engine.playBuffer(for: region)        // what is heard (a Follow Tempo stretch when there is one)
        let url = clipFileURL(clip)
        let offset = max(0, Int(region.offsetBeats * framesPerBeat))
        let wanted = Int(region.lengthBeats * framesPerBeat)
        // Progress: posted to the main thread only when the whole percent changes.
        var lastPercent = -1
        let report: (Double) -> Void = { [weak self] fraction in
            let percent = Int(fraction * 100)
            guard percent != lastPercent else { return }
            lastPercent = percent
            DispatchQueue.main.async {
                guard self?.regionJobStatus[regionID] != nil else { return }
                self?.regionJobStatus[regionID] = "\(kind.title) \(percent) %"
                self?.regionJobFraction[regionID] = fraction
            }
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let source = buffer ?? AudioClipStore.decode(url, to: rate) else {
                DispatchQueue.main.async { self?.regionJobStatus[regionID] = nil; self?.regionJobFraction[regionID] = nil; self?.flash("COULDN'T READ \(clip.name.uppercased())") }
                return
            }
            let count = max(0, min(wanted, source.frames - offset))
            var notes: [AudioToMIDI.Note] = []
            if count > 0 {
                let mono = AudioAnalysis.monoDecimated(left: source.left + offset, right: source.right + offset,
                                                       frames: count, sampleRate: rate)
                notes = kind == .notes
                    ? AudioToMIDI.extractNotes(mono.samples, sampleRate: mono.rate, progress: report)
                    : AudioToMIDI.extractDrums(mono.samples, sampleRate: mono.rate, progress: report)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.regionJobStatus[regionID] = nil
                self.regionJobFraction[regionID] = nil
                guard self.project.track(trackID)?.region(regionID) != nil else { return }          // deleted meanwhile
                self.placeExtractedNotes(notes, kind: kind, region: region, trackID: trackID, tempo: tempo)
            }
        }
    }

    /// Notes (seconds from the region's start) → a MIDI region on a new MIDI track under the source.
    func placeExtractedNotes(_ notes: [AudioToMIDI.Note], kind: ExtractionKind, region: Region, trackID: UUID, tempo: Double) {
        guard !notes.isEmpty else { flash(kind == .drums ? "NO DRUM HITS FOUND" : "NO NOTES FOUND"); return }
        let beatsPerSecond = tempo / 60
        let midiNotes = notes.map { n in
            MidiNote(pitch: n.pitch, startBeats: n.start * beatsPerSecond,
                     lengthBeats: max(MidiNote.minimumLengthBeats, (n.end - n.start) * beatsPerSecond), velocity: n.velocity)
        }.filter { $0.startBeats < region.lengthBeats }
        let suffix = kind == .drums ? "DRUMS" : "NOTES"
        var midiRegion = Region(kind: .midi, name: "\(region.name) \(suffix)", startBeats: region.startBeats, lengthBeats: region.lengthBeats)
        midiRegion.notes = midiNotes
        let sourceName = project.track(trackID)?.name ?? region.name
        var newTrack = Track(name: "\(sourceName) \(suffix)", kind: .midi)
        newTrack.color = .green
        equipNewInstrumentTrack(&newTrack)
        newTrack.regions = [midiRegion]
        edit(kind == .drums ? "Extract Drums" : "Extract Notes") { p in
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(newTrack, at: min(at, p.tracks.count))
        }
        selectedRegionID = midiRegion.id
        flash("\(midiNotes.count) \(kind == .drums ? "HITS" : "NOTES") → \(newTrack.name)")
    }
}
