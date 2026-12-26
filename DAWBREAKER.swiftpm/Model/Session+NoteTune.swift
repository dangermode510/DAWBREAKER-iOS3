// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The NOTES page: detecting a track's notes and editing them
//
// The pitch correction plug-ins (TUNE in the 500-series rack, PITCHLINE among the stock Audio
// FX) have a NOTES page beside their face: the audio
// regions of the track it sits on, drawn as notes on a piano roll (Editors/TuneNoteEditorView
// .swift). The notes and their edits live on each region's clip (Model/NoteTune.swift); the
// engine plays the clip rendered with them (Engine/NoteTuneCache.swift). Every edit here is one
// undo step; drags change the screen live and commit once when the finger lifts.

/// Where a region shows its clip's file seconds on the song's beats (one pass of the clip;
/// a looped region shows each pass). Follow Tempo regions measure the file in their own beats.
struct NoteTuneRegionMap {
    let region: Region
    let tempo: Double
    let clipSeconds: Double
    private var flex: FlexTimeMap? {
        region.followTempo && region.sourceTempo > 0
            ? FlexTimeMap(sourceTempo: region.sourceTempo, markers: region.warpMarkers) : nil
    }

    /// Content beats (from the clip's start) at file second `s`.
    func contentBeat(_ s: Double) -> Double { flex?.beat(atSeconds: s) ?? s * tempo / 60 }
    /// File second at content beat `b`.
    func second(atContentBeat b: Double) -> Double { flex?.seconds(atBeat: b) ?? b * 60 / max(tempo, 1) }
    /// One pass of the clip, in content beats.
    var passBeats: Double { max(contentBeat(clipSeconds), 1e-6) }

    /// The song beats file second `s` sounds at: once per pass that the region shows.
    func beats(at s: Double) -> [Double] {
        let c = contentBeat(s)
        var out: [Double] = []
        var pass = 0.0
        while true {
            let b = region.startBeats + pass * passBeats + c - region.offsetBeats
            if b > region.endBeats + 1e-9 { break }
            if b >= region.startBeats - 1e-9 { out.append(b) }
            guard region.looped else { break }
            pass += 1
            if pass > 512 { break }
        }
        return out
    }

    /// How far each pass the region shows is moved from the first (song beats): one pass, or
    /// every repeat of a looped region.
    var passShifts: [Double] {
        guard region.looped else { return [0] }
        let n = min(512, Int(((region.lengthBeats + region.offsetBeats) / passBeats).rounded(.up)) + 1)
        return (0..<max(1, n)).map { Double($0) * passBeats }
    }

    /// The first pass's song beat for file second `s` (may lie outside the region when trimmed).
    func beat(at s: Double) -> Double { region.startBeats + contentBeat(s) - region.offsetBeats }

    /// File second at song beat `b` (inside the region; looped passes fold back).
    func second(atBeat b: Double) -> Double {
        var c = b - region.startBeats + region.offsetBeats
        if region.looped && passBeats > 0 { c = c.truncatingRemainder(dividingBy: passBeats); if c < 0 { c += passBeats } }
        return second(atContentBeat: c)
    }
}

/// The keys a NOTES page takes while it was touched last (Session.noteKeys): each answers false
/// when the key is not the page's now (nothing picked), so the window with the key focus has it.
final class NoteKeyRoute {
    var arrow: (ArrowKey, _ shift: Bool, _ option: Bool) -> Bool = { _, _, _ in false }
    var selectAll: () -> Bool = { false }
}

extension Session {
    static let tuneTypeID = "danger.tune"
    /// The plug-ins that edit their track's notes: TUNE (a NOTES page) and PITCHLINE (its face's screen).
    static let notesPageTypeIDs: Set<String> = [tuneTypeID, KitEffects.pitchLine.typeID]

    /// The slot instance's type ID (Danger Audio plug-ins only).
    private func slotTypeID(_ instanceID: UUID) -> String? {
        project.allChannels.lazy.compactMap { $0.rack.slot(withInstance: instanceID)?.slot.source.internalTypeID }.first
    }

    /// The slot instance is TUNE (it has a LATENCY choice).
    func isTune(_ instanceID: UUID) -> Bool { slotTypeID(instanceID) == Session.tuneTypeID }

    /// The slot instance is PITCHLINE (its NOTES page wears PITCHLINE's crimson).
    func isPitchLine(_ instanceID: UUID) -> Bool { slotTypeID(instanceID) == KitEffects.pitchLine.typeID }

    /// The slot instance edits its track's notes (TUNE, PITCHLINE).
    func hasNotesPage(_ instanceID: UUID) -> Bool { slotTypeID(instanceID).map(Session.notesPageTypeIDs.contains) ?? false }

    /// The window's bar carries NOTES ⇄ FACE: TUNE, and PITCHLINE (its approved face draws the
    /// live correction; the notes are edited on the NOTES page).
    func hasNotesBarKey(_ instanceID: UUID) -> Bool { hasNotesPage(instanceID) }

    /// Both plug-ins open their direct effect face by default. NOTES is a separate,
    /// explicitly requested editor; the choice is per window/slot, never a DSP parameter.
    func showsTuneNotes(_ instanceID: UUID) -> Bool {
        tuneNotesPages.contains(instanceID)
    }

    /// NOTES ⇄ FACE on the plug-in window.
    func toggleTuneNotes(_ instanceID: UUID) {
        if tuneNotesPages.contains(instanceID) { tuneNotesPages.remove(instanceID) } else { tuneNotesPages.insert(instanceID) }
    }

    /// TUNE's LATENCY choice (0 AUTO, 1 LOW, 2 STUDIO).
    func tuneLatency(_ instanceID: UUID) -> Int {
        for c in project.allChannels {
            if let s = c.rack.slot(withInstance: instanceID)?.slot { return Int((s.parameters["tune.latency"] ?? 0).rounded()) }
        }
        return 0
    }

    /// Sets TUNE's LATENCY (one undo step). The engine rebuilds the graph so the delay TUNE
    /// reports, the delay compensation and Low Latency Mode all follow the path that plays.
    func setTuneLatency(_ instanceID: UUID, _ choice: Int) {
        let v = Double(min(max(choice, 0), TuneModule.latencyNames.count - 1))
        edit("TUNE Latency: \(TuneModule.latencyNames[Int(v)])") { p in
            for c in p.allChannels {
                guard let found = c.rack.slot(withInstance: instanceID) else { continue }
                p.update(c.id) { $0.rack.slots[found.index]?.parameters["tune.latency"] = v }
                return
            }
        }
    }

    /// The channel a TUNE or PITCHLINE instance sits on.
    func noteTuneChannel(_ instanceID: UUID) -> Track? {
        project.allChannels.first { $0.rack.slot(withInstance: instanceID) != nil }
    }

    /// The audio regions the NOTES page shows for a channel, in song order.
    func noteTuneRegions(_ trackID: UUID) -> [Region] {
        guard let t = project.track(trackID) else { return [] }
        return t.sortedRegions.filter { $0.kind == .audio && $0.audioClipID != nil }
    }

    func noteTuneMap(_ region: Region) -> NoteTuneRegionMap? {
        guard let id = region.audioClipID, let clip = project.audioClips.first(where: { $0.id == id }) else { return nil }
        return NoteTuneRegionMap(region: region, tempo: project.tempo, clipSeconds: clip.seconds)
    }

    func noteTuneDoc(_ clipID: UUID) -> NoteTuneDoc? {
        project.audioClips.first { $0.id == clipID }?.noteTune
    }

    /// Clips of the track still waiting for their notes.
    func noteTuneUndetected(_ trackID: UUID) -> [UUID] {
        var seen = Set<UUID>()
        return noteTuneRegions(trackID).compactMap(\.audioClipID).filter { id in
            guard seen.insert(id).inserted else { return false }
            return noteTuneDoc(id) == nil
        }
    }

    /// Finds the notes of a clip in the background (one undo step when they land). `again`
    /// replaces notes found before, and their edits. `done` runs on the main thread once the clip
    /// has notes (at once when it already had them), never when it can't be read.
    func detectNotes(clipID: UUID, again: Bool = false, done: (() -> Void)? = nil) {
        guard let clip = project.audioClips.first(where: { $0.id == clipID }) else { return }
        if !again && clip.noteTune != nil { done?(); return }
        if analyzingClipIDs.contains(clipID) {
            // Already finding its notes: run `done` with the rest when they land. Another job on
            // the clip (tempo, stretch) leaves it for now.
            if notesLanded[clipID] != nil, let done { notesLanded[clipID]?.append(done) }
            else if done != nil { flash("\(clip.name.uppercased()) IS BUSY: TRY AGAIN IN A MOMENT") }
            return
        }
        guard let buffer = engine.clips.buffer(for: clipID) else { flash("\(clip.name.uppercased()) IS NOT LOADED"); return }
        notesLanded[clipID] = done.map { [$0] } ?? []
        analyzingClipIDs.insert(clipID)
        clipJobs[clipID] = ClipJob(title: "FINDING NOTES", fraction: 0)
        let rate = engine.sampleRate
        let cache = engine.noteTune
        var lastPercent = -1
        let report: (Double) -> Void = { [weak self] f in
            let p = Int(f * 100)
            guard p != lastPercent else { return }
            lastPercent = p
            DispatchQueue.main.async { self?.setClipJob(clipID, fraction: f) }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            report(0.05)
            let analysis = cache.analysis(clipID: clipID, source: buffer, sampleRate: rate)
            report(0.75)
            let found = NoteTuneDSP.detect(left: buffer.left, right: buffer.right, frames: buffer.frames, sampleRate: rate,
                                           analysis: analysis, progress: { report(0.75 + 0.25 * $0) })
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clipID)
                self.clipJobs[clipID] = nil
                let doc = found?.0 ?? NoteTuneDoc()
                self.edit(again ? "Detect Notes Again" : "Detect Notes") { p in
                    guard let i = p.audioClips.firstIndex(where: { $0.id == clipID }) else { return }
                    p.audioClips[i].noteTune = doc
                }
                self.flash(doc.notes.isEmpty ? "NO NOTES FOUND IN \(clip.name.uppercased())"
                                             : "\(doc.notes.count) NOTES FOUND IN \(clip.name.uppercased())")
                let waiting = self.notesLanded.removeValue(forKey: clipID) ?? []
                for w in waiting { w() }
            }
        }
    }

    /// One edit to a clip's notes. `live` changes the screen only (a drag in progress); the
    /// drag's last step comes without it and is the undo step the engine hears.
    func editNotes(clipID: UUID, _ label: String, live: Bool = false, _ change: (inout NoteTuneDoc) -> Void) {
        editNotes([clipID: []], label, live: live, all: true) { doc, _, _ in change(&doc) }
    }

    /// The same change to the selected notes of several clips, as one undo step.
    func editNotes(_ selection: [UUID: Set<UUID>], _ label: String, live: Bool = false, all: Bool = false,
                   _ change: (inout NoteTuneDoc, UUID, Set<UUID>) -> Void) {
        if live {
            liveEdit { p in Session.changeNotes(&p, selection, all: all, change) }
        } else {
            edit(label) { p in Session.changeNotes(&p, selection, all: all, change) }
        }
    }

    private static func changeNotes(_ p: inout Project, _ selection: [UUID: Set<UUID>], all: Bool,
                                    _ change: (inout NoteTuneDoc, UUID, Set<UUID>) -> Void) {
        for (clipID, ids) in selection where all || !ids.isEmpty {
            guard let i = p.audioClips.firstIndex(where: { $0.id == clipID }), var doc = p.audioClips[i].noteTune else { continue }
            change(&doc, clipID, ids)
            p.audioClips[i].noteTune = doc
        }
    }

    /// A / B for every clip of the track: hear them as recorded (edits kept) or as edited.
    func setNoteTuneBypass(trackID: UUID, _ on: Bool) {
        let ids = Set(noteTuneRegions(trackID).compactMap(\.audioClipID))
        edit(on ? "Hear Original" : "Hear Edits") { p in
            for i in p.audioClips.indices where ids.contains(p.audioClips[i].id) { p.audioClips[i].noteTune?.bypass = on }
        }
    }

    func noteTuneBypassed(trackID: UUID) -> Bool {
        noteTuneRegions(trackID).compactMap(\.audioClipID).contains { noteTuneDoc($0)?.bypass == true }
    }
}
