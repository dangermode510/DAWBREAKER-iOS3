// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: region edits in the Tracks area (create, move, trim, loop, split, clipboard)

extension Session {
    // MARK: Snap and grid

    var beatsPerBar: Double { Double(max(project.timeSignature.beatsPerBar, 1)) }

    /// The grid line the arrangement draws at the current zoom (bar / beat / quarter-beat).
    var arrangementLineBeats: Double { ZoomGrid.lineBeats(pointsPerBeat: pointsPerBeat, beatsPerBar: beatsPerBar) }

    /// Arrangement snap size in beats (the Tracks area's snap IS the main snap, so it offers no Main).
    var arrangementSnapBeats: Double { arrangeSnap.beats(beatsPerBar: beatsPerBar, lineBeats: arrangementLineBeats) }

    /// The arrangement's Snap readout: Line / Cell show what the zoom has made them.
    var arrangementSnapReadout: String { arrangeSnap.readout(beatsPerBar: beatsPerBar, lineBeats: arrangementLineBeats) }

    /// Snap a beat to the arrangement's snap setting: the nearest line, or with Cell the start
    /// of the cell the beat falls in.
    func snapBeat(_ beat: Double) -> Double { arrangeSnap.place(beat, grid: arrangementSnapBeats) }

    // MARK: Creating regions (empty-area menu)

    func addMidiRegion(trackID: UUID, atBeat: Double, bars: Int = 4) {
        guard let t = project.track(trackID), t.kind == .midi else { return }
        let start = snapBeat(atBeat)
        let region = Region(kind: .midi, name: t.name, startBeats: start, lengthBeats: Double(bars) * beatsPerBar, looped: true)
        edit("Add MIDI region") { $0.update(trackID) { $0.regions.append(region) } }
        selectedRegionID = region.id
        growSong(to: region.endBeats)
    }

    /// The MIDI track a Create … Region lands on: `trackID` if it is a MIDI track; from the
    /// empty space under the tracks (nil), a new Software Instrument track.
    private func midiTrackForCreate(_ trackID: UUID?) -> UUID? {
        if let trackID {
            guard project.track(trackID)?.kind == .midi else { flash("MIDI REGIONS GO ON SOFTWARE INSTRUMENT TRACKS"); return nil }
            return trackID
        }
        return addTrack(kind: .midi)
    }

    /// On a track that can't hold MIDI (an audio track, a bus, a stack's main): a new Software
    /// Instrument track right below it, holding `region`, in one undo step. True if it did.
    private func midiRegionOnNewTrack(below trackID: UUID?, _ make: (String) -> Region, label: String) -> Bool {
        guard let trackID, let t = project.track(trackID), t.kind != .midi else { return false }
        var newTrack = Track(name: "MIDI \(project.tracks.count + 1)", kind: .midi)
        newTrack.color = .green
        equipNewInstrumentTrack(&newTrack)
        let r = make(newTrack.name)
        newTrack.regions = [r]
        edit(label) { p in
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(newTrack, at: min(at, p.tracks.count))
        }
        select(newTrack.id)
        selectedRegionID = r.id
        growSong(to: r.endBeats)
        flash("\(newTrack.name) ADDED BELOW \(t.name.uppercased()) · MIDI REGION AT BAR \(Int((r.startBeats / beatsPerBar).rounded(.down)) + 1)")
        return true
    }

    /// Create MIDI Region: an empty one-bar region at the bar that was clicked. On an audio
    /// track it goes on a new Software Instrument track right below.
    func createMidiRegion(trackID: UUID?, atBeat beat: Double) {
        let barStart = (max(0, beat) / beatsPerBar).rounded(.down) * beatsPerBar
        if midiRegionOnNewTrack(below: trackID, { Region(kind: .midi, name: $0, startBeats: barStart, lengthBeats: self.beatsPerBar) },
                                label: "Create MIDI Region") { return }
        guard let id = midiTrackForCreate(trackID) else { return }
        let start = (max(0, beat) / beatsPerBar).rounded(.down) * beatsPerBar
        addEmptyRegion(trackID: id, startBeat: start, lengthBeats: beatsPerBar)
        select(id)
    }

    enum SessionPlayerStyle: String, CaseIterable { case drummer = "Drummer", bass = "Bass", keys = "Keys" }

    /// Create Session Player Region: four bars played for you in the project key and tempo:
    /// a drum groove (General MIDI drums), a bass line on the progression, or keys chords.
    func createSessionPlayerRegion(trackID: UUID?, atBeat beat: Double, style: SessionPlayerStyle) {
        let start = (max(0, beat) / beatsPerBar).rounded(.down) * beatsPerBar
        let bars = 4
        if midiRegionOnNewTrack(below: trackID, { _ in
            var r = Region(kind: .midi, name: "\(style.rawValue) Player", startBeats: start, lengthBeats: Double(bars) * self.beatsPerBar, looped: true)
            r.notes = Session.sessionPlayerNotes(style, key: self.project.key, bars: bars, beatsPerBar: self.beatsPerBar)
            return r
        }, label: "Create Session Player Region") { return }
        guard let id = midiTrackForCreate(trackID) else { return }
        var r = Region(kind: .midi, name: "\(style.rawValue) Player", startBeats: start, lengthBeats: Double(bars) * beatsPerBar, looped: true)
        r.notes = Session.sessionPlayerNotes(style, key: project.key, bars: bars, beatsPerBar: beatsPerBar)
        edit("Create Session Player Region") { $0.update(id) { $0.regions.append(r) } }
        select(id)
        selectedRegionID = r.id
        growSong(to: r.endBeats)
        flash("\(style.rawValue.uppercased()) PLAYER · \(bars) BARS IN \(project.key.label)")
    }

    /// The Session Player's part. Progression i–VI–III–VII in minor-type scales, I–V–vi–IV
    /// otherwise, one chord per bar; velocities vary so it doesn't sound like a machine gun.
    static func sessionPlayerNotes(_ style: SessionPlayerStyle, key: MusicalKey, bars: Int, beatsPerBar: Double) -> [MidiNote] {
        let degrees = key.scale.degrees.isEmpty ? [0, 2, 4, 5, 7, 9, 11] : key.scale.degrees
        let minorish = degrees.count > 2 && degrees[2] == 3
        let progression = minorish ? [0, 5, 2, 6] : [0, 4, 5, 3]
        func pitch(_ step: Int, octaveBase: Int) -> Int {
            let n = degrees.count
            return octaveBase + key.root + degrees[((step % n) + n) % n] + 12 * (step >= 0 ? step / n : (step - n + 1) / n)
        }
        var notes: [MidiNote] = []
        let beats = Int(beatsPerBar.rounded())
        for bar in 0..<max(bars, 0) {
            let b0 = Double(bar) * beatsPerBar
            let chord = progression[bar % progression.count]
            switch style {
            case .drummer:
                if bar == 0 { notes.append(MidiNote(pitch: 49, startBeats: 0, lengthBeats: 0.5, velocity: 100)) }   // crash
                for e in 0..<(beats * 2) {                                                                          // hats, eighths
                    let open = bar == bars - 1 && e == beats * 2 - 1
                    notes.append(MidiNote(pitch: open ? 46 : 42, startBeats: b0 + Double(e) * 0.5, lengthBeats: 0.25, velocity: e % 2 == 0 ? 92 : 64))
                }
                for k in [0.0, 2.0, 2.5] where k < beatsPerBar { notes.append(MidiNote(pitch: 36, startBeats: b0 + k, lengthBeats: 0.25, velocity: k == 0 ? 112 : 96)) }
                for sn in stride(from: 1.0, to: beatsPerBar, by: 2.0) { notes.append(MidiNote(pitch: 38, startBeats: b0 + sn, lengthBeats: 0.25, velocity: 108)) }
                if bar == bars - 1, beatsPerBar >= 4 {                                                              // fill
                    for (i, t) in [3.0, 3.25, 3.5, 3.75].enumerated() { notes.append(MidiNote(pitch: [45, 45, 43, 43][i], startBeats: b0 + t, lengthBeats: 0.25, velocity: 90 + i * 6)) }
                }
            case .bass:
                let root = pitch(chord, octaveBase: 36), fifth = pitch(chord + 4, octaveBase: 36)
                let line: [(Double, Int, Double, Int)] = [(0, root, 1.25, 110), (1.5, root, 0.5, 88), (2, fifth, 1, 100), (3.5, root + 12, 0.5, 92)]
                for (t, p, len, v) in line where t < beatsPerBar {
                    notes.append(MidiNote(pitch: p, startBeats: b0 + t, lengthBeats: min(len, beatsPerBar - t), velocity: v))
                }
            case .keys:
                let voicing = [pitch(chord, octaveBase: 60), pitch(chord + 2, octaveBase: 60), pitch(chord + 4, octaveBase: 60)]
                for (i, p) in voicing.enumerated() {
                    notes.append(MidiNote(pitch: p, startBeats: b0, lengthBeats: beatsPerBar * 0.5 - 0.05, velocity: 84 - i * 4))
                    if beatsPerBar >= 4 { notes.append(MidiNote(pitch: p, startBeats: b0 + beatsPerBar * 0.5 + 0.5, lengthBeats: beatsPerBar * 0.5 - 0.6, velocity: 72 - i * 4)) }
                }
            }
        }
        return notes.sorted { $0.startBeats < $1.startBeats }
    }

    /// Pencil in the Tracks area: a new empty region (MIDI on a MIDI track, audio on an audio
    /// track — an empty audio region is a placeholder to record or paste into).
    func addEmptyRegion(trackID: UUID, startBeat: Double, lengthBeats: Double) {
        guard let t = project.track(trackID), t.kind == .midi || t.kind == .audio else { return }
        let start = snapBeat(startBeat)
        let length = max(Region.minimumLengthBeats, lengthBeats)
        let r = Region(kind: t.kind == .midi ? .midi : .audio, name: t.name, startBeats: start, lengthBeats: length)
        edit("Pencil region") { $0.update(trackID) { $0.regions.append(r) } }
        selectedRegionID = r.id
        growSong(to: r.endBeats)
    }

    // MARK: Moving, trimming, looping

    /// Select All / Select All Inside Cycle: every region (or every region touching the cycle).
    func selectAllRegions(insideCycle: Bool) {
        let tr = project.transport
        let ids = project.tracks.flatMap { $0.regions }.filter { r in
            !insideCycle || (r.endBeats > tr.loopStartBeats && r.startBeats < tr.loopEndBeats)
        }.map(\.id)
        tracksMarquee = nil
        selectedRegionIDs = Set(ids)
        selectedRegionID = ids.first
        flash(ids.isEmpty ? (insideCycle ? "NO REGIONS INSIDE THE CYCLE" : "NO REGIONS") : "\(ids.count) REGION\(ids.count == 1 ? "" : "S") SELECTED")
    }

    func moveRegion(_ id: UUID, trackID: UUID, toBeat: Double, commit: Bool) {
        let start = dragBeat(toBeat)
        if commit {
            edit("Move region") { $0.update(trackID) { $0.update(region: id) { $0.startBeats = start } } }
        } else {
            liveEdit { $0.update(trackID) { $0.update(region: id) { $0.startBeats = start } } }
        }
    }

    /// Drag a region onto another track of the same kind (MIDI clip → MIDI track, audio → audio).
    /// `rows` is how many tracks up (negative) or down (positive) the finger travelled.
    func moveRegion(_ id: UUID, fromTrack trackID: UUID, rows: Int, toBeat: Double) {
        // Rows count the tracks on screen (a collapsed stack hides its subtracks).
        let shown = project.arrangeTracks
        guard rows != 0, let from = shown.firstIndex(where: { $0.id == trackID }),
              let region = shown[from].regions.first(where: { $0.id == id }) else {
            moveRegion(id, trackID: trackID, toBeat: toBeat, commit: true); return
        }
        let to = from + rows
        guard shown.indices.contains(to), shown[to].kind == shown[from].kind else {
            moveRegion(id, trackID: trackID, toBeat: toBeat, commit: true); return
        }
        let target = shown[to].id
        var moved = region
        moved.startBeats = dragBeat(toBeat)
        edit("Move region") { p in
            p.update(trackID) { $0.regions.removeAll { $0.id == id } }
            p.update(target) { $0.regions.append(moved) }
        }
        select(target)
        selectedRegionID = id
    }

    func placementBeat(_ request: ClipPlacement.Request, text: String) -> Double? {
        guard let r = project.track(request.track)?.region(request.region) else { return nil }
        let limit: Double
        switch request.field {
        case .spot:
            limit = SongEnd.beats(bars: SongEnd.maximumBars, beatsPerBar: project.timeSignature.beatsPerBar) - r.lengthBeats
        case .slip:
            // Offsets into audio use the file's playback map. Preserve the full visible span.
            guard let source = audioContentBeats(r), !r.looped else { return nil }
            limit = max(0, source - r.lengthBeats)
        }
        return ClipPlacement.beats(text, limit: limit) { frame in
            let seconds = frame / engine.sampleRate
            return request.field == .spot ? seconds * project.tempo / 60 : r.flexMap(projectTempo: project.tempo).beat(atSeconds: seconds)
        }
    }

    func placeClip(_ request: ClipPlacement.Request, text: String) {
        guard let value = placementBeat(request, text: text),
              let original = project.track(request.track)?.region(request.region) else { return }
        // Spot after a drag of a selection: the others move the same distance.
        let delta = value - original.startBeats
        let others = request.field == .spot ? regionOrigins(Set(request.group)) : [:]
        let othersEnd = others.values.map { $0.region.endBeats + delta }.max() ?? 0
        edit(request.field.rawValue) { p in
            p.update(request.track) { t in t.update(region: request.region) { r in
                if request.field == .spot { r.startBeats = value } else { r.offsetBeats = value }
            } }
            if request.field == .spot {
                for (id, o) in others { p.update(o.track) { $0.update(region: id) { $0.startBeats = max(0, o.region.startBeats + delta) } } }
                p.lengthBars = SongEnd.grown(bars: p.lengthBars, toCover: max(value + original.lengthBeats, othersEnd),
                                             beatsPerBar: p.timeSignature.beatsPerBar)
            }
        }
    }

    func shuffleClip(_ id: UUID, on trackID: UUID, later: Bool) {
        guard let regions = project.track(trackID)?.sortedRegions,
              let index = regions.firstIndex(where: { $0.id == id }) else { return }
        let first = later ? index : index - 1
        guard regions.indices.contains(first), regions.indices.contains(first + 1) else { return }
        let left = regions[first], right = regions[first + 1]
        guard let pair = ClipPlacement.swapped(left: left, right: right) else { return }
        edit("Shuffle Clips") { p in p.update(trackID) { t in
            t.update(region: left.id) { $0.startBeats = pair.leftStart }
            t.update(region: right.id) { $0.startBeats = pair.rightStart }
        } }
    }

    /// Trim: drag the start (left) or end (right) edge. The content stays where it was.
    func trimRegion(_ id: UUID, trackID: UUID, leftEdgeTo: Double? = nil, rightEdgeTo: Double? = nil, commit: Bool) {
        // Snap first: snapBeat reads `project`, which must not happen inside project.update.
        let original = liveEditBase?.track(trackID)?.region(id) ?? project.track(trackID)?.region(id)
        // On release: the drag mode's landing, then an audio edge to a zero crossing (if set).
        func land(_ x: Double) -> Double {
            guard commit else { return x }
            let b = dragBeat(x)
            return original.map { zeroCrossingEdge(b, of: $0) } ?? b
        }
        let left = leftEdgeTo.map(land)
        let right = rightEdgeTo.map(land)
        func apply(_ r: inout Region) {
            if let original { r = original }
            if let x = left { r = r.trimmingStart(to: x) }
            if let x = right { r = r.trimmingEnd(to: x) }
        }
        if commit {
            edit("Trim region") { $0.update(trackID) { $0.update(region: id, apply) } }
        } else {
            liveEdit { $0.update(trackID) { $0.update(region: id, apply) } }
        }
        if commit, let r = project.track(trackID)?.region(id) { growSong(to: r.endBeats) }
    }

    /// Loop tool: drag the upper-right handle; the content repeats to fill the length.
    func loopRegion(_ id: UUID, trackID: UUID, rightEdgeTo: Double, commit: Bool) {
        let end = snapBeat(rightEdgeTo)      // before the update (exclusivity)
        func apply(_ r: inout Region) {
            r.setLooping(true)   // one repeat = the length before looping
            if r.kind == .audio { r.loopLengthBeats = r.audioLoopPeriod }
            r.lengthBeats = max(Region.minimumLengthBeats, end - r.startBeats)
        }
        if commit {
            edit("Loop region") { $0.update(trackID) { $0.update(region: id, apply) } }
        } else {
            liveEdit { $0.update(trackID) { $0.update(region: id, apply) } }
        }
        if let r = project.track(trackID)?.region(id) { growSong(to: r.endBeats) }
    }

    /// ⌥-drag on a clip's start or end grabber: stretch the clip and its notes. `original` is
    /// the clip as it was when the drag began, so the stretch never compounds.
    func stretchRegion(_ id: UUID, trackID: UUID, original: Region, leftEdgeTo: Double? = nil, rightEdgeTo: Double? = nil, commit: Bool) {
        var start = original.startBeats, end = original.endBeats
        if let l = leftEdgeTo { start = min(snapBeat(l), end - Region.minimumLengthBeats) }
        if let r = rightEdgeTo { end = max(snapBeat(r), start + Region.minimumLengthBeats) }
        var new = original.stretched(toStart: max(0, start), end: end)
        if original.kind == .audio {
            // Flex Time: the audio fills the new length, pitch kept. Done through Follow Tempo
            // (Model/FlexTimeEdits.swift): its own tempo scales with the length, no new file.
            guard project.settings.flexMode.flexOn else {
                if commit { flash("FLEX IS OFF — TURN IT ON IN SETTINGS › PROJECT › FLEX") }
                return
            }
            let f = (end - max(0, start)) / max(original.lengthBeats, 1e-9)
            new = original
            new.rescaleContent(by: f)
            new.startBeats = max(0, start)
            new.lengthBeats = end - max(0, start)
            new.sourceTempo = (original.followsTempo ? original.sourceTempo : project.tempo) * f
            new.followTempo = true
        }
        if commit { edit("Stretch region") { $0.update(trackID) { $0.update(region: id) { $0 = new } } } }
        else { liveEdit { $0.update(trackID) { $0.update(region: id) { $0 = new } } } }
        growSong(to: new.endBeats)
    }

    func nudgeRegion(_ id: UUID, trackID: UUID, bars: Double) {
        guard let r = project.track(trackID)?.region(id) else { return }
        moveRegion(id, trackID: trackID, toBeat: max(0, r.startBeats + bars * beatsPerBar), commit: true)
    }

    // MARK: Region tools: copy, split, fade, rename, mute, delete

    /// Start a range without retaining an unrelated clip, automation point or mixer slot.
    func beginTracksMarquee() {
        setKeyFocus(.tracks)
        selectedRegionID = nil
        selectedRegionIDs = []
        selectedAutomationPoints = []
        pluginSlotFocus = nil
        marqueeInsertionBeat = nil
    }

    /// One unsnapped click places the insertion/playhead at the precise location.
    func tapTracksMarquee(atBeat beat: Double) {
        beginTracksMarquee()
        tracksMarquee = nil
        let b = max(0, beat)
        locate(beats: b)
        marqueeInsertionBeat = b
    }

    private enum MarqueeEdit { case split, delete, gain(Double) }

    /// Cmd-C or the region menu: separate the selected audio, without touching the clipboard.
    func isolateMarquee(_ m: MarqueeRange) { editTracksMarquee(m, operation: .split) }

    /// Delete removes ONLY audio inside the selected lanes and beats; no ripple.
    func deleteMarquee(_ m: MarqueeRange) { editTracksMarquee(m, operation: .delete) }

    /// Ctrl-Shift-Up/Down: isolate a highlighted section and change its gain in the same undo
    /// step. Subsequent presses change the newly selected audio clips, using their real gain.
    func stepTracksClipGain(by delta: Double) {
        guard keyFocus == .tracks else { return }
        if let m = tracksMarquee {
            editTracksMarquee(m, operation: .gain(delta))
            return
        }
        let ids = selectedRegionIDs.union(selectedRegionID.map { [$0] } ?? [])
        let origins = regionOrigins(ids).filter { $0.value.region.kind == .audio }
            .mapValues { (track: $0.track, decibels: $0.region.gainDecibels) }
        guard let anchor = selectedRegionID.flatMap({ origins[$0] == nil ? nil : $0 }) ?? origins.keys.first else { return }
        setClipGain(origins, delta: delta, anchor: anchor, commit: true)
    }

    private func editTracksMarquee(_ m: MarqueeRange, operation: MarqueeEdit) {
        guard m.isValid else { flash("SELECT A TIME RANGE"); return }
        var replacements: [UUID: [Region]] = [:]
        var picked: [UUID] = []
        var hitCount = 0
        for id in m.tracks {
            guard let t = project.track(id) else { continue }
            var out: [Region] = []
            var changed = false
            for r in t.regions {
                guard let parts = m.partition(r) else { out.append(r); continue }
                if t.frozenClipID != nil { flash("UNFREEZE THE TRACK BEFORE EDITING AUDIO"); return }
                hitCount += 1
                if let before = parts.before { out.append(before) }
                switch operation {
                case .delete: break
                case .split:
                    out.append(parts.middle); picked.append(parts.middle.id)
                case .gain(let delta):
                    var middle = parts.middle
                    middle.gainDecibels = ClipGain.clamp(middle.gainDecibels + delta)
                    out.append(middle); picked.append(middle.id)
                }
                if let after = parts.after { out.append(after) }
                changed = true
            }
            if changed { replacements[id] = out }
        }
        guard hitCount > 0 else { flash("NO AUDIO IN MARQUEE SELECTION"); return }
        let label: String
        switch operation {
        case .split: label = "Split at selection"
        case .delete: label = "Delete Marquee Selection"
        case .gain: label = "Clip Gain"
        }
        edit(label) { p in
            for (id, regions) in replacements { p.update(id) { $0.regions = regions } }
        }
        tracksMarquee = nil
        selectedRegionIDs = Set(picked)
        selectedRegionID = picked.first
        flash(label.uppercased())
    }

    /// Shift-drag (or ⌥-drag) by the middle with the Pointer: a copy of the region lands where it was dropped; the original stays.
    func copyRegion(_ id: UUID, fromTrack trackID: UUID, rows: Int, toBeat: Double) {
        let shown = project.arrangeTracks
        guard let from = shown.firstIndex(where: { $0.id == trackID }),
              var copy = shown[from].regions.first(where: { $0.id == id }) else { return }
        let to = from + rows
        guard shown.indices.contains(to), shown[to].kind == shown[from].kind else {
            flash("A COPY CAN ONLY GO ON A TRACK OF THE SAME KIND"); return
        }
        let start = dragBeat(toBeat)
        guard start != copy.startBeats || rows != 0 else { return }   // dropped where it started: nothing to copy
        copy.id = UUID()
        copy.startBeats = start
        for i in copy.notes.indices { copy.notes[i].id = UUID() }; copy.renewMIDITakeNoteIDs()
        let target = shown[to].id
        edit("Copy region") { $0.update(target) { $0.regions.append(copy) } }
        selectedRegionID = copy.id
        growSong(to: copy.endBeats)
    }

    /// Fade tool: drag in from a region's edge. Lengths are clamped so the fades never overlap.
    /// Crossfade (Model/Crossfades.swift): the two audio clips `left` and `right` (as they were when
    /// the drag began) get a crossfade of `length` beats centred where they meet; 0 takes it off.
    /// A live step while dragging, one undo step at the end.
    func setCrossfade(left: Region, right: Region, trackID: UUID, length: Double, commit: Bool) {
        let content = audioContentBeats(left)
        let pair = Crossfade.applied(left: left, right: right, length: length, leftContentBeats: content)
        func apply(_ p: inout Project) {
            p.update(trackID) { t in
                t.update(region: left.id) { $0 = pair.left }
                t.update(region: right.id) { $0 = pair.right }
            }
        }
        if commit { edit("Crossfade", apply) } else { liveEdit(apply) }
        let shown = Crossfade.length(pair.left, pair.right)
        showReadout(trackID, "Crossfade", shown > 0 ? String(format: "%.2f beats", shown) : "Off")
    }

    func setFade(_ id: UUID, trackID: UUID, fadeIn: Double? = nil, fadeOut: Double? = nil, commit: Bool) {
        // A side with a crossfade: the asked length becomes the crossfade's, on both clips.
        if let t = project.track(trackID), let r = t.region(id), (fadeIn == nil) != (fadeOut == nil),
           let p = Crossfade.active(r, atStart: fadeIn != nil, in: t.regions) {
            setCrossfade(left: p.left, right: p.right, trackID: trackID, length: max(0, fadeIn ?? fadeOut ?? 0), commit: commit)
            return
        }
        func apply(_ r: inout Region) {
            if let f = fadeIn { r.fadeInBeats = min(max(0, f), r.lengthBeats - r.fadeOutBeats) }
            if let f = fadeOut { r.fadeOutBeats = min(max(0, f), r.lengthBeats - r.fadeInBeats) }
        }
        if commit { edit("Fade") { $0.update(trackID) { $0.update(region: id, apply) } } }
        else { liveEdit { $0.update(trackID) { $0.update(region: id, apply) } } }
        if let r = project.track(trackID)?.region(id) {
            if fadeIn != nil { showReadout(trackID, "Fade In", String(format: "%.2f beats", r.fadeInBeats)) }
            if fadeOut != nil { showReadout(trackID, "Fade Out", String(format: "%.2f beats", r.fadeOutBeats)) }
        }
    }

    /// Where a scissors cut lands: the nearest snap line, or exactly under the finger when the
    /// snap is off ("(none)").
    func scissorsBeat(_ beat: Double) -> Double { snapBeat(beat) }

    func splitRegion(trackID: UUID, atBeat: Double) {
        // Snap (and zero crossing) first: never read `project` inside an edit.
        let cut = zeroCrossingCut(scissorsBeat(atBeat), trackID: trackID)
        edit("Split region") { $0.update(trackID) { $0.split(at: cut) } }
    }

    func renameRegion(_ id: UUID, trackID: UUID, _ name: String) {
        let trimmed = NameText.oneLine(name)
        guard !trimmed.isEmpty else { return }
        edit("Rename region") { $0.update(trackID) { $0.update(region: id) { $0.name = trimmed } } }
    }

    func deleteRegion(_ id: UUID, trackID: UUID) {
        edit("Delete region") { $0.update(trackID) { $0.regions.removeAll { $0.id == id } } }
        if selectedRegionID == id { selectedRegionID = nil }
    }

    /// Region menu › Mute Region, the Inspector's Mute row: every selected clip (audio and MIDI,
    /// on any track) when `id` is one of several picked, else just it. One undo step.
    func setRegionMuted(_ id: UUID, trackID: UUID, _ muted: Bool) {
        guard project.track(trackID)?.region(id) != nil else { return }
        setRegionsMuted(selectedRegionIDs.contains(id) ? selectedRegionIDs : [id], muted)
    }

    /// ⌃M in the Tracks area: mutes every selected clip, or unmutes them when all are muted.
    func toggleMuteSelectedRegions() {
        let ids = selectedRegionIDs.isEmpty ? Set(selectedRegionID.map { [$0] } ?? []) : selectedRegionIDs
        let picked = project.tracks.flatMap { $0.regions.filter { ids.contains($0.id) } }
        guard !picked.isEmpty else { flash("SELECT CLIPS TO MUTE (⌃M)"); return }
        setRegionsMuted(ids, !picked.allSatisfy(\.muted))
    }

    /// Sets `muted` on every clip in `ids`, on whatever track it sits; one undo step.
    private func setRegionsMuted(_ ids: Set<UUID>, _ muted: Bool) {
        let tracks = project.tracks.filter { $0.regions.contains { ids.contains($0.id) } }.map(\.id)
        guard !tracks.isEmpty else { return }
        edit((muted ? "Mute " : "Unmute ") + (ids.count > 1 ? "Regions" : "Region")) { p in
            for id in tracks {
                p.update(id) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].muted = muted } }
            }
        }
        if ids.count > 1 { flash("\(ids.count) REGIONS \(muted ? "MUTED" : "UNMUTED")") }
    }

    func setRegionColor(_ regionID: UUID, trackID: UUID, _ color: TrackColor?) {
        edit("Region color") { $0.update(trackID) { $0.update(region: regionID) { $0.color = color } } }
    }

    // MARK: Clipboard (Cut / Copy / Paste / Duplicate)

    /// Cut / Copy keep one region here; Paste puts a copy back (new IDs) on a track of its kind.
    struct ClipboardRegion {
        var region: Region; var kind: TrackKind
        /// The rest of a multi-region Copy / Cut: each with its track offset (rows) from `region`'s.
        var others: [(region: Region, kind: TrackKind, rows: Int)] = []
    }

    func copyRegionToClipboard(_ id: UUID, trackID: UUID) {
        if selectedRegionIDs.count > 1, selectedRegionIDs.contains(id) { copySelectedRegions(); return }
        guard let t = project.track(trackID), let r = t.region(id) else { return }
        regionClipboard = ClipboardRegion(region: r, kind: t.kind)
        lastCopySource = .regions
        flash("COPIED \(r.name.uppercased())")
    }

    func cutRegion(_ id: UUID, trackID: UUID) {
        if selectedRegionIDs.count > 1, selectedRegionIDs.contains(id) { copySelectedRegions(); deleteSelectedRegions(); return }
        copyRegionToClipboard(id, trackID: trackID)
        deleteRegion(id, trackID: trackID)
    }

    /// Paste at `atBeat` (snapped) onto `trackID` (a menu's own track), else the selected track,
    ///: copy a clip, pick another track, paste, and the copy lands there. Audio clips
    /// land only on audio tracks and MIDI clips only on MIDI tracks. Several copied clips keep
    /// their spacing in time and across tracks, counted from the target track; one that would
    /// land past the last track or on a track of the other kind is left out.
    func pasteRegion(onTrack trackID: UUID?, atBeat: Double) {
        guard let clip = regionClipboard else { flash("NOTHING TO PASTE"); return }
        let shown = project.arrangeTracks
        let kinds = shown.map(\.kind)
        let rowOf: (UUID?) -> Int? = { id in id.flatMap { id in shown.firstIndex { $0.id == id } } }
        guard let row0 = ClipPaste.targetRow(asked: rowOf(trackID), selected: rowOf(selectedChannelID),
                                             firstKind: clip.kind, trackKinds: kinds) else {
            flash("NO \(clip.kind == .midi ? "MIDI" : "AUDIO") TRACK TO PASTE ONTO"); return
        }
        let all: [(region: Region, kind: TrackKind, rows: Int)] = [(clip.region, clip.kind, 0)] + clip.others
        let rows = ClipPaste.placements(target: row0, clips: all.map { (kind: $0.kind, rows: $0.rows) }, trackKinds: kinds)
        let start = snapBeat(atBeat)
        var placed: [(UUID, Region)] = []
        for (k, o) in all.enumerated() {
            guard let row = rows[k] else { continue }
            var c = o.region
            c.id = UUID()
            c.startBeats = max(0, start + (o.region.startBeats - clip.region.startBeats))
            for i in c.notes.indices { c.notes[i].id = UUID() }
            c.renewMIDITakeNoteIDs()
            placed.append((shown[row].id, c))
        }
        guard let first = placed.first else {
            let want = clip.kind == .midi ? "MIDI" : "AUDIO"
            flash(all.count == 1 ? "\(want) CLIPS PASTE ONTO \(want) TRACKS: SELECT ONE FIRST" : "NO TRACK OF THE RIGHT KIND THERE TO PASTE ONTO")
            return
        }
        edit(placed.count == 1 ? "Paste region" : "Paste regions") { p in for (tid, reg) in placed { p.update(tid) { $0.regions.append(reg) } } }
        if placed.count > 1 { selectedRegionIDs = Set(placed.map { $0.1.id }) }
        selectedRegionID = first.1.id
        growSong(to: placed.map { $0.1.endBeats }.max() ?? first.1.endBeats)
        let skipped = all.count - placed.count
        let name = project.track(first.0)?.name.uppercased() ?? ""
        flash((placed.count == 1 ? "PASTED ON \(name)" : "PASTED \(placed.count) REGIONS") + (skipped > 0 ? " (\(skipped) HAD NO TRACK OF THEIR KIND)" : ""))
    }

    /// A copy placed straight after the region.
    func duplicateRegion(_ id: UUID, trackID: UUID) {
        guard let r = project.track(trackID)?.region(id) else { return }
        copyRegion(id, fromTrack: trackID, rows: 0, toBeat: r.endBeats)
    }
}

// MARK: - Automatic crossfades (Model/Crossfades.swift › AutoCrossfade)

extension Session {
    /// Every audio track whose clips this edit moved, added or trimmed gets crossfades at the
    /// joins those clips make (inside the same undo step: called from `edit`).
    func autoCrossfade(_ p: inout Project, since base: Project) {
        let length = AutoCrossfade.beats(ms: AppSettings.shared.autoCrossfadeMs, tempo: p.tempo)
        for i in p.tracks.indices where p.tracks[i].kind == .audio {
            let before = base.track(p.tracks[i].id)?.regions ?? []
            let touched = AutoCrossfade.touched(before: before, after: p.tracks[i].regions)
            guard !touched.isEmpty else { continue }
            p.tracks[i].regions = AutoCrossfade.apply(p.tracks[i].regions, touched: touched, length: length, content: audioContentBeats)
        }
    }
}
