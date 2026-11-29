// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: KARATE SAMPLER on the typing keyboard
//
// Which KARATE SAMPLER has the keys, and what its keys do (rules in Model/ChopKeys.swift, the
// presses in UI/KeyHost.swift). A KARATE SAMPLER has them while its window shows: open on the
// focused track, not tucked to the edge, pop-up windows not hidden. A pad key plays like a pad
// controller: into the MIDI input when KARATE SAMPLER's track is where the MIDI goes (so it records,
// like any keyboard), else straight to the instrument.

/// A pad key held down: its note, and the instrument it went to straight (nil = the MIDI input).
struct ChopPress {
    let note: Int
    weak var instance: KitInstance?
}

extension Session {
    /// Only the front Q-Sampler with an explicitly enabled keyboard map takes plain keys.
    var quickSamplerWithKeys: QuickSamplerInstance? {
        guard pluginWindowsInFront, let front = shownPluginWindows.last, let track = windowTrackID,
              chopKeysRecord(track),
              stockDescriptor(for: front)?.typeID == QuickSamplerStock.typeID,
              let sampler = engine.stockInstance(for: front) as? QuickSamplerInstance,
              sampler.patch.mode == .slice, sampler.patch.mapToKeys else { return nil }
        return sampler
    }

    /// The KARATE SAMPLER whose window shows (the front one if several), with its track.
    var chopWithKeys: (instance: KitInstance, trackID: UUID)? {
        guard !pluginWindowsTucked, !popUpsHidden, let track = windowTrackID else { return nil }
        for id in shownPluginWindows.reversed() where stockDescriptor(for: id)?.typeID == Chop.typeID {
            if let inst = engine.stockInstance(for: id) as? KitInstance { return (inst, track) }
        }
        return nil
    }

    /// A pad key went down: the shown bank's pad `local` (0 … 15) is selected and plays. The
    /// press it returns lets the same note go when the key comes up, by the same way.
    func chopPadDown(_ local: Int, velocity: Int) -> ChopPress? {
        guard let chop = chopWithKeys else { return nil }
        let inst = chop.instance
        let note = ChopWork.of(inst).padKeyDown(inst, local: local)
        let viaInput = chopKeysRecord(chop.trackID)
        if viaInput { liveNoteOn(note, velocity: velocity) } else { inst.noteOn(note, velocity: velocity) }
        return ChopPress(note: note, instance: viaInput ? nil : inst)
    }

    /// The pad key came up.
    func chopPadUp(_ press: ChopPress) {
        if let inst = press.instance { inst.noteOff(press.note) } else { liveNoteOff(press.note) }
    }

    /// [ / ]: the bank before / after.
    func chopBank(up: Bool) {
        guard let inst = chopWithKeys?.instance else { return }
        let now = Chop.shownBank(inst.model.values)
        let next = ChopKeys.bank(from: now, up: up, count: Chop.bankCount)
        guard next != now else { flash("KARATE SAMPLER: BANK \(now + 1)"); return }
        ChopWork.of(inst).showBank(inst, next)
        flash("KARATE SAMPLER: BANK \(next + 1) · \(Chop.sources[Chop.stem(ofBank: next, inst.model.values).map { $0 + 1 } ?? 0])")
    }

    /// ← / →: the selected pad's cut, one step of the Tracks area's Snap.
    func chopMoveCut(_ steps: Int) {
        guard let inst = chopWithKeys?.instance else { return }
        ChopWork.of(inst).moveCut(inst, steps: steps, beats: arrangementSnapBeats, songTempo: project.tempo)
    }

    /// Pad keys go through the MIDI input (and record) when KARATE SAMPLER's track is where the MIDI goes.
    private func chopKeysRecord(_ track: UUID) -> Bool {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        return (armed ?? selectedChannelID) == track
    }
}
