// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Region menu › Audio: Extract Notes, Extract Drums, Stem Separation
//
// Each works on exactly what the region plays (from its trim offset, one pass of the clip, at
// most the region's length) and puts the result under the source track, lined up with the
// region, as one undoable edit:
//   Extract Notes     → a new MIDI track with one MIDI region of the detected notes.
//   Extract Drums     → a new MIDI track, GM drum notes (kick 36, snare 38, hats 42 / 46).
//   Stem Separation   → one new audio track per stem, each clip lined up with the region:
//                         All Stems              VOCALS, DRUMS, BASS, GUITAR, OTHER (source muted)
//                         Vocals + Instrumental  VOCALS and everything else (source muted)
//                         Vocals / Drums / Bass / Guitar / Other Instruments   that one stem;
//                                                the source keeps playing
//                       Muting is like Bounce in Place, so a full split plays instead of doubling.
// The work runs on a background queue; the region shows a progress bar ("NOTES 40 %") while it runs.
// Entry points other screens call (the Audio Editor's Functions menu): `extractNotes`,
// `extractDrums`, `separateStems`, each (regionID:trackID:).

extension Session {

    func extractNotes(regionID: UUID, trackID: UUID) { extract(.notes, regionID: regionID, trackID: trackID) }
    func extractDrums(regionID: UUID, trackID: UUID) { extract(.drums, regionID: regionID, trackID: trackID) }
    func separateStems(regionID: UUID, trackID: UUID, choice: StemChoice = .allStems) {
        extract(.stems, regionID: regionID, trackID: trackID, stems: choice)
    }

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

    /// What a region's job shows on the region while it runs ("STEMS 35 %"), nil when idle.
    func extractionStatus(for regionID: UUID) -> String? { regionJobStatus[regionID] }

    private func extract(_ kind: ExtractionKind, regionID: UUID, trackID: UUID, stems: StemChoice = .allStems) {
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
        let url = store.audioFolder.appendingPathComponent(clip.fileName)
        let offset = max(0, Int(region.offsetBeats * framesPerBeat))
        let wanted = Int(region.lengthBeats * framesPerBeat)
        // Enough files for the AI model's outputs (it may make one more: PIANO).
        let stemIDs = stems.outputs(ai: true).map { _ in UUID() }
        let stemURLs = stemIDs.map { store.audioFolder.appendingPathComponent("\($0.uuidString).wav") }
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)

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
            var stemsOK = false
            // What the stems came out as: names, sample rate, length, and whether the AI made them.
            var stemNames = stems.names(ai: false)
            var stemRate = rate
            var stemFrames = count
            var stemsByAI = false
            if count > 0 {
                switch kind {
                case .notes, .drums:
                    let mono = AudioAnalysis.monoDecimated(left: source.left + offset, right: source.right + offset,
                                                           frames: count, sampleRate: rate)
                    // Extract Notes: the AI model (Engine/NeuralNotes.swift) when it can run,
                    // else the signal-processing estimate.
                    notes = kind == .notes
                        ? (NeuralNotes.extractNotes(mono.samples, sampleRate: mono.rate, progress: report)
                           ?? AudioToMIDI.extractNotes(mono.samples, sampleRate: mono.rate, progress: report))
                        : AudioToMIDI.extractDrums(mono.samples, sampleRate: mono.rate, progress: report)
                case .stems:
                    // The AI model (Engine/StemSeparatorAI.swift) works at 44.1 kHz on the file;
                    // without it (switched off, or it can't load) the signal-processing splitter runs.
                    if NeuralNotes.enabled, DemucsStems.loader.isBundled, let ai = AudioClipStore.decode(url, to: DemucsStems.sampleRate) {
                        let f44 = DemucsStems.sampleRate * 60 / tempo
                        let off44 = max(0, Int(region.offsetBeats * f44))
                        let count44 = max(0, min(Int(region.lengthBeats * f44), ai.frames - off44))
                        let outs = stems.outputs(ai: true)
                        if count44 > 0, let ok = DemucsStems.separate(left: ai.left + off44, right: ai.right + off44, count: count44,
                                                                       outputs: outs.map { $0.map(\.name) },
                                                                       to: Array(stemURLs.prefix(outs.count)), progress: report) {
                            stemsOK = ok; stemsByAI = true
                            stemNames = stems.names(ai: true); stemRate = DemucsStems.sampleRate; stemFrames = count44
                        }
                    }
                    if !stemsByAI {
                        let outs = stems.outputs(ai: false)
                        stemsOK = StemSeparator.separate(left: source.left + offset, right: source.right + offset, count: count,
                                                         sampleRate: rate, outputs: outs, to: Array(stemURLs.prefix(outs.count)), progress: report)
                    }
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.regionJobStatus[regionID] = nil
                self.regionJobFraction[regionID] = nil
                guard self.project.track(trackID)?.region(regionID) != nil else {          // deleted meanwhile
                    stemURLs.forEach { try? FileManager.default.removeItem(at: $0) }; return
                }
                switch kind {
                case .notes, .drums:
                    self.placeExtractedNotes(notes, kind: kind, region: region, trackID: trackID, tempo: tempo)
                case .stems:
                    guard stemsOK else {
                        stemURLs.forEach { try? FileManager.default.removeItem(at: $0) }
                        self.flash("STEM SEPARATION FAILED"); return
                    }
                    let n = stemNames.count
                    stemURLs.dropFirst(n).forEach { try? FileManager.default.removeItem(at: $0) }
                    self.placeStems(ids: Array(stemIDs.prefix(n)), urls: Array(stemURLs.prefix(n)), names: stemNames, frames: Int64(stemFrames),
                                    rate: stemRate, region: region, trackID: trackID, choice: stems, byAI: stemsByAI)
                }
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
        newTrack.regions = [midiRegion]
        edit(kind == .drums ? "Extract Drums" : "Extract Notes") { p in
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(newTrack, at: min(at, p.tracks.count))
        }
        selectedRegionID = midiRegion.id
        flash("\(midiNotes.count) \(kind == .drums ? "HITS" : "NOTES") → \(newTrack.name)")
    }

    private func placeStems(ids: [UUID], urls: [URL], names: [String], frames: Int64, rate: Double, region: Region, trackID: UUID,
                            choice: StemChoice, byAI: Bool) {
        let sourceName = project.track(trackID)?.name ?? region.name
        func color(_ name: String) -> TrackColor {
            switch name {
            case "VOCALS": return .amber
            case "DRUMS": return .red
            case "BASS": return .violet
            case "GUITAR": return .orange
            case "PIANO": return .blue
            default: return .teal
            }
        }
        var clips: [AudioClip] = []
        var tracks: [Track] = []
        for (i, name) in names.enumerated() {
            let clip = AudioClip(id: ids[i], name: "\(region.name) \(name)", fileName: urls[i].lastPathComponent,
                                 sampleRate: rate, frames: frames, channels: 2)
            var t = Track(name: "\(sourceName) \(name)", kind: .audio)
            t.color = color(name)
            var r = Region(kind: .audio, name: clip.name, startBeats: region.startBeats, lengthBeats: region.lengthBeats, audioClipID: clip.id)
            r.fadeInBeats = region.fadeInBeats
            r.fadeOutBeats = region.fadeOutBeats
            r.gainDecibels = region.gainDecibels
            t.regions = [r]
            clips.append(clip)
            tracks.append(t)
        }
        edit("Stem Separation") { p in
            p.audioClips.append(contentsOf: clips)
            if choice.mutesOriginal { p.update(trackID) { $0.update(region: region.id) { $0.muted = true } } }
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(contentsOf: tracks, at: min(at, p.tracks.count))
        }
        let how = byAI ? " (AI)" : ""
        if choice == .single(.piano) && !byAI {
            flash("PIANO NEEDS THE AI MODEL: GAVE OTHER INSTRUMENTS UNDER \(sourceName.uppercased())")
        } else {
            flash(choice.mutesOriginal ? "\(tracks.count) STEMS\(how) UNDER \(sourceName.uppercased()) · ORIGINAL MUTED"
                                       : "\(names.joined(separator: " + "))\(how) UNDER \(sourceName.uppercased())")
        }
    }
}
