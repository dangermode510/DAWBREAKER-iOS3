// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MIDI Groove Pool

extension Session {
    /// Capture this clip's performed timing and accents into the song's Groove Pool.
    func captureGroove(regionID: UUID, trackID: UUID) {
        guard let region = project.track(trackID)?.region(regionID), region.kind == .midi,
              project.groovePool.count < GrooveTemplate.maximumCount else { return }
        let used = Set(project.groovePool.map(\.name))
        let base = String(region.name.prefix(48)) + " Groove"
        var name = base, number = 2
        while used.contains(name) { name = "\(base) \(number)"; number += 1 }
        guard let groove = GrooveTemplate.capture(name: name, notes: region.playbackNotes,
                                                  origin: region.offsetBeats, length: region.lengthBeats,
                                                  beatsPerBar: project.timeSignature.beatsPerBar) else {
            flash("NO MIDI NOTES TO EXTRACT"); return
        }
        edit("Capture Groove") { $0.groovePool.append(groove) }
        flash("GROOVE SAVED: \(name.uppercased())")
    }

    /// Write a saved groove to every selected MIDI clip in one undo step. The project model
    /// retains the original note array in undo history; the audio callback gets ordinary notes.
    func applyGroove(_ grooveID: UUID, regionID: UUID, trackID: UUID) {
        guard let groove = project.groovePool.first(where: { $0.id == grooveID }) else { return }
        let targets = regionParamTargets(regionID, trackID: trackID)
        guard !targets.isEmpty else { return }
        edit("Apply Groove") { p in
            for target in targets {
                p.update(target.track) { $0.update(region: target.region) { r in
                    // A region's active Quantize would otherwise snap the new groove away
                    // again at playback. Write its current quantized timing first, then turn
                    // that grid off while leaving transpose/gate playback rows intact.
                    var timing = r.params
                    timing.transpose = 0; timing.velocity = 0; timing.dynamics = 100
                    timing.gateTime = 100; timing.delayTicks = 0
                    let source = timing.quantizes
                        ? RegionQuantize.apply(r.notes, base: r.startBeats - r.offsetBeats, timing)
                        : r.notes
                    r.notes = groove.applying(to: source, origin: r.offsetBeats,
                                              end: r.offsetBeats + r.lengthBeats)
                    r.params.quantize = .off
                } }
            }
        }
        flash("GROOVE APPLIED: \(groove.name.uppercased())")
    }

    func removeGroove(_ grooveID: UUID) {
        guard project.groovePool.contains(where: { $0.id == grooveID }) else { return }
        edit("Remove Groove") { $0.groovePool.removeAll { $0.id == grooveID } }
    }
}
