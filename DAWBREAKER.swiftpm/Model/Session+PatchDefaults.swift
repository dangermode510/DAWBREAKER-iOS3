// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: patches from the Library (patch menu)
//
// Hold a patch in Library › Audio Patches (factory or yours) or Patches:
//   New Track with Patch · Replace Patch · Set as Default for New › Audio Track (Software
//   Instrument Track for an instrument patch) · Rename · Delete · Favorites · Save Patch for
//   Selected Track…
// The default (Model/AudioTrackInput.swift › PatchDefaults) loads on every new track of its
// kind (Session.addTrack): its Audio FX, Efx Rack, console, trim, and on audio tracks Input
// Monitoring and the Input.

extension Session {
    /// The patch a reference points at (a factory audio patch or one you saved), if it is still there.
    func patch(ref: String) -> ChannelStripSetting? {
        if let id = PatchDefaults.factoryID(ref) { return FactoryChains.audioPatchChains.first(where: { $0.id == id })?.audioPatch }
        if let name = PatchDefaults.userName(ref) { return savedPatches.first { $0.name == name } }
        return nil
    }

    /// Set as Default for New: the reference kept for this kind of track ("" = none).
    func defaultPatchRef(for kind: TrackKind) -> String {
        guard store.usesAppDefaults else { return "" }
        switch kind {
        case .audio: return AppSettings.shared.defaultAudioPatch
        case .midi: return AppSettings.shared.defaultInstrumentPatch
        case .bus, .master: return ""
        }
    }

    /// The patch a new track of this kind starts with.
    func defaultPatch(for kind: TrackKind) -> ChannelStripSetting? { patch(ref: defaultPatchRef(for: kind)) }

    /// Set as Default for New › Audio Track / Software Instrument Track ("" clears it).
    func setDefaultPatch(_ ref: String, for kind: TrackKind) {
        guard kind == .audio || kind == .midi else { return }
        let resolved = ref.isEmpty ? nil : patch(ref: ref)
        guard ref.isEmpty || resolved.map({ Session.trackKind(for: $0) == kind }) == true else {
            flash("PATCH NOT FOUND — DEFAULT UNCHANGED")
            return
        }
        let app = AppSettings.shared
        switch kind {
        case .audio:
            app.defaultAudioPatch = ref
            // A prior explicit New Track choice (including No Patch) would
            // otherwise mask the new default indefinitely.
            if store.usesAppDefaults {
                var options = NewTrackOptions.load()
                options.audioPatch = nil
                options.format = nil
                options.save()
            }
        case .midi: app.defaultInstrumentPatch = ref
        case .bus, .master: return
        }
        patchListVersion += 1
        let what = kind == .audio ? "AUDIO TRACKS" : "SOFTWARE INSTRUMENT TRACKS"
        if let p = resolved { flash("NEW \(what) START WITH \(p.name.uppercased())") } else { flash("NEW \(what) START EMPTY") }
    }

    /// The kind of track a patch makes: Software Instrument for an instrument patch, else Audio.
    static func trackKind(for patch: ChannelStripSetting) -> TrackKind { patch.isInstrumentPatch ? .midi : .audio }

    /// New Track with Patch: a track of the patch's kind below the others, named after it.
    @discardableResult
    func newTrack(with patch: ChannelStripSetting) -> UUID {
        let id = addTrack(kind: Session.trackKind(for: patch), patch: patch, name: patch.name.uppercased())
        flash("NEW TRACK WITH \(patch.name.uppercased())")
        return id
    }

    /// Rename a saved patch; its default and favorite follow the new name.
    func renameChannelPatch(_ patch: ChannelStripSetting, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != patch.name else { return }
        guard !savedPatches.contains(where: { $0.name == n }) else { flash("A PATCH NAMED \(n.uppercased()) ALREADY EXISTS"); return }
        do {
            try store.renamePatch(patch, to: n)
        } catch {
            let reason = (error as? ImportLimits.Refused)?.reason ?? error.localizedDescription
            flash("PATCH NOT RENAMED: \(reason.uppercased())")
            return
        }
        let app = AppSettings.shared
        app.defaultAudioPatch = PatchDefaults.renamed(app.defaultAudioPatch, from: patch.name, to: n)
        app.defaultInstrumentPatch = PatchDefaults.renamed(app.defaultInstrumentPatch, from: patch.name, to: n)
        if store.usesAppDefaults {
            var options = NewTrackOptions.load()
            if let ref = options.audioPatch { options.audioPatch = PatchDefaults.renamed(ref, from: patch.name, to: n) }
            options.midiPatch = PatchDefaults.renamed(options.midiPatch, from: patch.name, to: n)
            options.save()
        }
        let favorites = LibraryFavorites.shared
        if favorites.contains(LibraryFavorites.patchID(patch.name)) {
            favorites.remove(LibraryFavorites.patchID(patch.name))
            favorites.add(LibraryFavorites.patchID(n))
        }
        patchListVersion += 1
        flash("RENAMED PATCH \(n.uppercased())")
    }
}
