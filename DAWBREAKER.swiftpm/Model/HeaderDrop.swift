// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Library drops on the track headers
//
// Tyrone's zones (2026-11-04): the Library / Inspector on the left, the track headers in the
// middle, the arrangement on the right. What a Library drag does depends on where it lands:
//
//   Track headers ← a sound     a choice opens where it landed: Sample to Keyboard (a new
//                               track with Quick Sampler, the sound mapped from C1), Add to
//                               BreakBoss (onto a pad of the BreakBoss under the finger, the
//                               selected one, the first one, or a new BreakBoss track), Cancel.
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
            sampleDropChoice = SampleDropChoice(payload: payload, trackID: trackID, point: point)
        case .folder:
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

    // MARK: Add to BreakBoss

    /// The BreakBoss a sound dropped on `trackID` goes to: that track's, else the selected
    /// track's, else the first one in the song (nil = none yet).
    func breakBossTrack(near trackID: UUID?) -> UUID? {
        func isBB(_ id: UUID?) -> Bool {
            guard let id, let t = project.track(id) else { return false }
            return t.instrument?.source.internalTypeID == BreakBossStock.descriptor.typeID
        }
        if isBB(trackID) { return trackID }
        if isBB(selectedChannelID) { return selectedChannelID }
        return project.tracks.first { $0.instrument?.source.internalTypeID == BreakBossStock.descriptor.typeID }?.id
    }

    /// Puts the dropped sound on `pad` of the BreakBoss near `trackID` (a new BreakBoss track
    /// when the song has none).
    func addSampleToBreakBoss(_ payload: DragPayload, pad: Int, near trackID: UUID?) {
        guard let url = payload.fileURL, pad >= 0, pad < Pad.count else { return }
        // BreakBoss copies the file on its own queue, after this drop's folder access has
        // closed, so it gets a private copy taken while the folder is open.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BreakBossDrop-\(UUID().uuidString)", isDirectory: true)
        let copy = folder.appendingPathComponent(url.lastPathComponent)
        let copied = payload.withScope { () -> Bool in
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return (try? FileManager.default.copyItem(at: url, to: copy)) != nil
        }
        guard copied else { flash("COULDN'T READ \(url.lastPathComponent.uppercased())"); return }
        let target: UUID
        if let existing = breakBossTrack(near: trackID) {
            target = existing
        } else {
            var track = Track(name: "BREAKBOSS", kind: .midi)
            track.color = .green
            track.instrument = InstrumentSlot(source: .internalModule(typeID: BreakBossStock.descriptor.typeID))
            edit("Add BreakBoss") { $0.tracks.append(track) }
            target = track.id
        }
        select(target)
        deliverToBreakBoss(copy, folder: folder, pad: pad, trackID: target, name: url.deletingPathExtension().lastPathComponent, attempts: 20)
    }

    /// A new BreakBoss is made when its track is applied; wait for it (briefly) if needed.
    private func deliverToBreakBoss(_ file: URL, folder: URL, pad: Int, trackID: UUID, name: String, attempts: Int) {
        if let bb = breakBoss(on: trackID) {
            bb.controller.importSample(file, toPad: pad) {
                try? FileManager.default.removeItem(at: folder)
            }
            let padName = Pad(rawValue: pad)?.label ?? "PAD \(pad + 1)"
            flash("\(name.uppercased()) → BREAKBOSS \(padName) (PAD \(pad + 1))")
        } else if attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.deliverToBreakBoss(file, folder: folder, pad: pad, trackID: trackID, name: name, attempts: attempts - 1)
            }
        } else {
            flash("BREAKBOSS DIDN'T LOAD")
        }
    }

    /// The pad a sound's name suggests (kick → KICK, 808 → 808, hat → HAT…); otherwise the
    /// first empty pad of that BreakBoss, else PERC 1.
    func suggestedPad(for name: String, trackID: UUID?) -> Int {
        if let pad = Session.padFromName(name) { return pad }
        if let id = breakBossTrack(near: trackID), let bb = breakBoss(on: id),
           let empty = Pad.rackOrder.first(where: { bb.controller.emptyPads.contains($0) }) {
            return empty
        }
        return Pad.perc1.rawValue
    }

    static func padFromName(_ name: String) -> Int? {
        let n = " " + name.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ") + " "
        func has(_ words: String...) -> Bool { words.contains { n.contains($0) } }
        if has("808") { return Pad.bass808.rawValue }
        if has("open hat", "openhat", "open hh", " oh ", "open hi") { return Pad.openHat.rawValue }
        if has("hat", " hh ", "hihat", "hi hat") { return Pad.hat.rawValue }
        if has("kick", " kck", " bd ", "bassdrum", "bass drum") { return Pad.kick.rawValue }
        if has("snare", " snr", " sd ") { return Pad.snare.rawValue }
        if has("clap", " clp") { return Pad.clap.rawValue }
        if has("rim", "snap", "stick") { return Pad.rim.rawValue }
        if has("tom hi", "hi tom", "high tom") { return Pad.tomHigh.rawValue }
        if has("tom") { return Pad.tomLow.rawValue }
        if has("crash", "ride", "cymbal", " cym") { return Pad.cymbal.rawValue }
        if has("perc", "shaker", "conga", "bongo", "cowbell", "tamb") { return Pad.perc1.rawValue }
        return nil
    }

    /// Where the BreakBoss choice says the sound will go.
    func breakBossTargetText(near trackID: UUID?) -> String {
        guard let id = breakBossTrack(near: trackID), let t = project.track(id) else { return "New BreakBoss track" }
        return "BreakBoss on \(t.name)"
    }
}
