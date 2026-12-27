// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

extension Project {
    /// Explicit instrument/lane classification (not isPadTrack, because sampler slices are
    /// pad addresses, not necessarily drums). An 808 lane defaults to pitched bass.
    func masterPitchDrumTrack(_ track: Track) -> Bool {
        if let lane = track.seqLane {
            // Only an explicitly chosen Drum Piece, actual kit pad or source classification
            // is a drum. A custom imported lane's nil row does not make every sample drums.
            if lane.row?.kind == .drum { return true }
            if let pad = lane.pad, pad != .bass808 { return true }
        }
        guard let slot = track.instrument else { return false }
        if let typeID = slot.source.internalTypeID {
            if StockCatalog.descriptor(for: typeID)?.instrumentCategory == .drums { return true }
            if typeID == QuickSamplerStock.typeID {
                let patch = QuickSamplerStock.patch(from: slot.auState)
                return patch.masterPitchDrum ?? MasterPitchRules.drumSound(patch.sampleName)
            }
        }
        if let component = slot.source.auv3Component,
           DangerAudioApp.of(fourCharCodes: component.fourCharCodes)?.instrumentCategory == .drums { return true }
        return false
    }

    func masterPitchExempt(_ track: Track) -> Bool {
        !track.kind.isTrack || track.playback.noTranspose || masterPitchDrumTrack(track)
    }

    func masterPitchOffset(_ track: Track) -> Int {
        guard masterPitchSemitones != 0 else { return 0 }
        return masterPitchExempt(track) ? 0 : MasterPitchRules.clamped(masterPitchSemitones)
    }

    /// A sampler can receive a file previously printed by Master Pitch; apply only the
    /// difference so Sample to Keyboard does not shift it a second time.
    func masterPitchSamplerDelta(_ track: Track, patch: QSPatch) -> Int {
        guard masterPitchSemitones != 0 || (patch.masterPitchBakedSemitones ?? 0) != 0 else { return 0 }
        return MasterPitchRules.delta(master: masterPitchSemitones, baked: patch.masterPitchBakedSemitones,
                                      exempt: masterPitchExempt(track))
    }

    /// Mixed audio tracks can hold a kick and a melodic sample. Test the actual clip's source,
    /// not the track name or the region label (which the user can freely rename).
    func masterPitchExempt(_ track: Track, clip: AudioClip?) -> Bool {
        masterPitchExempt(track) || masterPitchDrumSource(track, clip: clip)
    }

    // No Transpose is a reversible track setting, not intrinsic file classification.
    func masterPitchDrumSource(_ track: Track, clip: AudioClip?) -> Bool {
        if masterPitchDrumTrack(track) { return true }
        guard let clip else { return false }
        return clip.masterPitchDrum ?? MasterPitchRules.drumSound(clip.name)
    }

    func masterPitchDelta(_ track: Track, clip: AudioClip?) -> Int {
        guard masterPitchSemitones != 0 || (clip?.masterPitchBakedSemitones ?? 0) != 0 else { return 0 }
        return MasterPitchRules.delta(master: masterPitchSemitones, baked: clip?.masterPitchBakedSemitones,
                                      exempt: masterPitchExempt(track, clip: clip))
    }

    /// Used only by in-project renders; all-pitched files remember the current absolute
    /// offset. A mixed file must stay exactly as printed (its drums are now inseparable).
    func stampMasterPitch(_ clip: inout AudioClip, sources: [(Track, [Region])]) {
        var drums = false
        var pitches: Set<Int> = []
        func stampPitched(_ track: Track, _ source: AudioClip?) {
            let baked = MasterPitchRules.clamped(source?.masterPitchBakedSemitones ?? 0)
            pitches.insert(track.playback.noTranspose ? baked : MasterPitchRules.clamped(masterPitchSemitones))
        }
        for (track, regions) in sources {
            if regions.isEmpty && track.frozenClipID == nil { continue }
            if masterPitchDrumTrack(track) { drums = true; continue }
            if let frozen = track.frozenClipID,
               let original = audioClips.first(where: { $0.id == frozen }) {
                if masterPitchDrumSource(track, clip: original) { drums = true } else { stampPitched(track, original) }
                continue
            }
            if regions.isEmpty { continue }
            if track.kind == .midi {
                let baked = track.instrument.flatMap { slot -> Int? in
                    guard slot.source.internalTypeID == QuickSamplerStock.typeID else { return nil }
                    return QuickSamplerStock.patch(from: slot.auState).masterPitchBakedSemitones
                }
                pitches.insert(track.playback.noTranspose ? MasterPitchRules.clamped(baked ?? 0) : MasterPitchRules.clamped(masterPitchSemitones))
                continue
            }
            for r in regions {
                let source = audioClips.first { $0.id == r.audioClipID }
                if masterPitchDrumSource(track, clip: source) { drums = true } else { stampPitched(track, source) }
            }
        }
        clip.masterPitchDrum = drums
        // A mixed-offset pitched-only print preserves its existing relative tuning; use
        // the current Master Pitch as its aggregate reference rather than declaring it drums.
        clip.masterPitchBakedSemitones = !pitches.isEmpty && !drums
            ? (pitches.count == 1 ? pitches.first : MasterPitchRules.clamped(masterPitchSemitones)) : nil
    }
}

extension MasterPitchRules {
    /// Main thread. Only a library item's explicit saved type outranks its real source name;
    /// then use the existing folder classification when the name contains no type at all.
    static func importedDrumClassification(_ url: URL, scope: Data? = nil) -> Bool? {
        var ids = [LibraryFavorites.importedSoundID(url)]
        if let scope, let top = SampleFolders.bookmarkedFolders().first(where: { $0.scope == scope }) {
            ids.append("sound." + top.id + "/" + LibrarySearchFiles.relative(url, to: top.url))
        }
        for id in ids {
            if let type = SoundTagStore.shared.of(id).type {
                return drumType(type, words: [], explicitlyTagged: true)
            }
        }
        let words = SoundFacts.words(url.deletingPathExtension().lastPathComponent)
        if let type = SampleType.classify(words) { return drumType(type, words: words) }
        for folder in url.deletingLastPathComponent().pathComponents.suffix(3).reversed() {
            let words = SoundFacts.words(folder)
            if let type = SampleType.classify(words) { return drumType(type, words: words) }
        }
        return nil
    }
}
