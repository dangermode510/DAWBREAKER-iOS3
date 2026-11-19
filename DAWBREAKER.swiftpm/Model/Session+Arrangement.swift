// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: whole-arrangement edits (Bounce in Place, Join, Insert Silence, Delete Section, song length)

extension Session {
    // MARK: Region menu: Bounce in Place, Join

    /// Bounce in Place: the region through the track's plug-ins to audio, on a new audio track
    /// right under it; the original region is muted.
    func bounceInPlace(_ regionID: UUID, trackID: UUID) {
        guard let t = project.track(trackID), let r = t.region(regionID), t.kind != .bus else { return }
        guard t.frozenClipID == nil else { flash("UNFREEZE \(t.name) FIRST"); return }
        let frames = Int64(r.lengthBeats * 60 / max(project.tempo, 1) * engine.sampleRate)
        guard frames > 0 else { return }
        guard beginRender("BOUNCING \(r.name.uppercased())") else { return }
        let live = storeLivePluginStates()
        var solo = live
        solo.transport.loopEnabled = false
        solo.update(trackID) { tt in for i in tt.regions.indices where tt.regions[i].id != regionID { tt.regions[i].muted = true } }
        let clipID = UUID()
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
        engine.renderTrack(trackID, preRack: false, fromBeat: r.startBeats, frames: frames, to: url, using: solo, restore: live,
                           progress: { [weak self] p in self?.renderProgress(p) }) { [self] ok in
            endRender()
            guard ok else { try? FileManager.default.removeItem(at: url); flash("BOUNCE FAILED"); return }
            let clip = AudioClip(id: clipID, name: "\(r.name) BNC", fileName: url.lastPathComponent, sampleRate: engine.sampleRate, frames: frames, channels: 2)
            var newTrack = Track(name: "\(t.name) BNC", kind: .audio)
            newTrack.color = t.color
            newTrack.regions = [Region(kind: .audio, name: clip.name, startBeats: r.startBeats, lengthBeats: r.lengthBeats, audioClipID: clipID)]
            edit("Bounce in Place") { p in
                p.audioClips.append(clip)
                p.update(trackID) { $0.update(region: regionID) { $0.muted = true } }
                let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
                p.tracks.insert(newTrack, at: min(at, p.tracks.count))
            }
            flash("BOUNCED TO \(newTrack.name)")
        }
    }

    /// The regions Join would merge on a track: every region the Marquee selection touches; else
    /// the selected regions on that track (drag-select, Shift-click, a tapped stack); else the
    /// clips stacked on top of `regionID` (two Flashback captures over each other).
    func joinCandidates(trackID: UUID, regionID: UUID? = nil) -> [Region] {
        guard let t = project.track(trackID) else { return [] }
        if let m = tracksMarquee, m.tracks.contains(trackID) {
            return t.sortedRegions.filter { $0.endBeats > m.start && $0.startBeats < m.end }
        }
        let picked = t.sortedRegions.filter { selectedRegionIDs.contains($0.id) }
        if picked.count >= 2 { return picked }
        if let regionID {
            let stack = Session.overlapStack(regionID, in: t.regions)
            if stack.count >= 2 { return t.sortedRegions.filter { stack.contains($0.id) } }
        }
        return []
    }

    /// Join: the regions in the Marquee selection become one. MIDI notes merge exactly as they
    /// play (loops unrolled); audio is rendered (the regions alone, before the plug-ins).
    func joinRegions(trackID: UUID, regionID: UUID? = nil) {
        let parts = joinCandidates(trackID: trackID, regionID: regionID)
        guard parts.count >= 2, let t = project.track(trackID) else { flash("SELECT TWO OR MORE REGIONS ON ONE TRACK TO JOIN"); return }
        guard Set(parts.map(\.kind)).count == 1 else { flash("JOIN: ALL MIDI OR ALL AUDIO"); return }
        let start = parts.map(\.startBeats).min() ?? 0, end = parts.map(\.endBeats).max() ?? 0
        let ids = Set(parts.map(\.id))
        if parts[0].kind == .midi {
            let joined = Session.joinedMidiRegion(parts)
            edit("Join") { p in p.update(trackID) { tt in tt.regions.removeAll { ids.contains($0.id) }; tt.regions.append(joined) } }
            selectedRegionIDs = []
            selectedRegionID = joined.id
            tracksMarquee = nil
            flash("JOINED \(parts.count) REGIONS: \(joined.notes.count) NOTES ON ONE CLIP")
            return
        }
        let frames = Int64((end - start) * 60 / max(project.tempo, 1) * engine.sampleRate)
        guard beginRender("JOINING \(parts.count) REGIONS") else { return }
        let live = storeLivePluginStates()
        var only = live
        only.transport.loopEnabled = false
        only.update(trackID) { tt in for i in tt.regions.indices where !ids.contains(tt.regions[i].id) { tt.regions[i].muted = true } }
        let clipID = UUID()
        try? FileManager.default.createDirectory(at: store.audioFolder, withIntermediateDirectories: true)
        let url = store.audioFolder.appendingPathComponent("\(clipID.uuidString).wav")
        engine.renderTrack(trackID, preRack: true, fromBeat: start, frames: frames, to: url, using: only, restore: live,
                           progress: { [weak self] p in self?.renderProgress(p) }) { [self] ok in
            endRender()
            guard ok else { try? FileManager.default.removeItem(at: url); flash("JOIN FAILED"); return }
            let clip = AudioClip(id: clipID, name: "\(parts[0].name) JOIN", fileName: url.lastPathComponent, sampleRate: engine.sampleRate, frames: frames, channels: 2)
            let joined = Region(kind: .audio, name: parts[0].name, startBeats: start, lengthBeats: end - start, audioClipID: clipID)
            edit("Join") { p in
                p.audioClips.append(clip)
                p.update(trackID) { tt in tt.regions.removeAll { ids.contains($0.id) }; tt.regions.append(joined) }
            }
            selectedRegionID = joined.id
            tracksMarquee = nil
            flash("JOINED \(parts.count) REGIONS ON \(t.name)")
        }
    }

    /// MIDI Join: one region from the first start to the last end holding every note as heard.
    /// Where clips overlapped, the overlap is removed: notes of one pitch that overlap (the same
    /// note in two stacked captures, or one ringing into another) become one note from the first
    /// start to the last end at the louder velocity. Notes that only touch stay two notes.
    static func joinedMidiRegion(_ parts: [Region]) -> Region {
        let start = parts.map(\.startBeats).min() ?? 0, end = parts.map(\.endBeats).max() ?? 0
        var r = Region(kind: .midi, name: parts.sorted { $0.startBeats < $1.startBeats }.first?.name ?? "MIDI", startBeats: start, lengthBeats: end - start)
        let played = parts.filter { !$0.muted }.flatMap { $0.playedNotes() }.map { n in
            var m = n; m.id = UUID(); m.startBeats = n.startBeats - start; return m
        }
        r.notes = mergedOverlaps(played)
        // Recorded pedal / wheels / bend as heard (Model/MidiControls.swift), in time order.
        var shifted: [MidiControl] = []
        for part in parts where !part.muted {
            for c in part.playedControls() {
                var m: MidiControl = c
                m.beat = c.beat - start
                shifted.append(m)
            }
        }
        // Stable sort by beat: equal beats keep their order.
        let order: [Int] = shifted.indices.sorted { (a: Int, b: Int) -> Bool in
            let ba: Double = shifted[a].beat, bb: Double = shifted[b].beat
            if ba != bb { return ba < bb }
            return a < b
        }
        r.controls = order.map { (i: Int) -> MidiControl in shifted[i] }
        return r
    }

    /// Same-pitch notes that overlap become one (first start → last end, louder velocity).
    /// Sorted by start, then pitch.
    static func mergedOverlaps(_ notes: [MidiNote]) -> [MidiNote] {
        let eps = 1e-9
        var out: [MidiNote] = []
        for pitch in Set(notes.map(\.pitch)) {
            var run: MidiNote?
            for n in notes.filter({ $0.pitch == pitch }).sorted(by: { $0.startBeats < $1.startBeats }) {
                if var cur = run, n.startBeats < cur.endBeats - eps || abs(n.startBeats - cur.startBeats) < eps {
                    let e = max(cur.endBeats, n.endBeats)
                    cur.velocity = max(cur.velocity, n.velocity)
                    cur.lengthBeats = e - cur.startBeats
                    run = cur
                } else {
                    if let cur = run { out.append(cur) }
                    run = n
                }
            }
            if let cur = run { out.append(cur) }
        }
        return out.sorted { $0.startBeats < $1.startBeats || ($0.startBeats == $1.startBeats && $0.pitch < $1.pitch) }
    }

    // MARK: Workspace menu: Insert Silence, Delete Section

    /// Clips now reach `beat`: the Song End marker moves out to the bar they end in (never in).
    func growSong(to beat: Double) {
        let bars = SongEnd.grown(bars: project.lengthBars, toCover: beat, beatsPerBar: project.timeSignature.beatsPerBar)
        if bars != project.lengthBars { project.lengthBars = bars }
    }

    /// Regions laid end to end from `start`, in order (clip id, name, length in beats).
    static func endToEnd(_ items: [(UUID, String, Double)], from start: Double) -> [Region] {
        var beat = start
        return items.map { item in
            let r = Region(kind: .audio, name: item.1, startBeats: beat, lengthBeats: item.2, audioClipID: item.0)
            beat += item.2
            return r
        }
    }

    /// The section the workspace menu works on: the Marquee selection, else the cycle range.
    var editSection: (start: Double, end: Double)? {
        if let m = tracksMarquee, m.end > m.start { return (m.start, m.end) }
        let tr = project.transport
        if tr.loopEnabled, tr.loopEndBeats > tr.loopStartBeats { return (tr.loopStartBeats, tr.loopEndBeats) }
        return nil
    }

    /// Insert Silence: everything from the section's start moves later by its length (regions
    /// crossing the start are cut there first; automation moves too).
    func insertSilence() {
        guard let sec = editSection else { flash("SELECT A SECTION WITH THE MARQUEE TOOL OR SET THE CYCLE"); return }
        let len = sec.end - sec.start
        edit("Insert Silence") { p in
            for i in p.tracks.indices { Session.insertSilence(&p.tracks[i], at: sec.start, length: len) }
            p.lengthBars += Int((len / Double(max(p.timeSignature.beatsPerBar, 1))).rounded(.up))
        }
        tracksMarquee = nil
    }

    /// Delete Section: what is inside the section goes, everything after it moves earlier to
    /// close the gap (regions crossing its edges are cut there first; automation too).
    func deleteSection() {
        guard let sec = editSection else { flash("SELECT A SECTION WITH THE MARQUEE TOOL OR SET THE CYCLE"); return }
        edit("Delete Section") { p in
            for i in p.tracks.indices { Session.deleteSection(&p.tracks[i], from: sec.start, to: sec.end) }
        }
        tracksMarquee = nil
    }

    /// Cut every region crossing `beat` (bounded, in case a cut is refused).
    static func cutAll(_ t: inout Track, at beat: Double) {
        var guardCount = 0
        while guardCount < 64, t.regions.contains(where: { $0.startBeats < beat - 1e-9 && $0.endBeats > beat + 1e-9 }) {
            let before = t.regions.count
            t.split(at: beat)
            if t.regions.count == before { break }
            guardCount += 1
        }
    }

    static func insertSilence(_ t: inout Track, at start: Double, length len: Double) {
        guard len > 0 else { return }
        cutAll(&t, at: start)
        for i in t.regions.indices where t.regions[i].startBeats >= start - 1e-9 { t.regions[i].startBeats += len }
        for k in t.automation.indices {
            for j in t.automation[k].points.indices where t.automation[k].points[j].beat >= start { t.automation[k].points[j].beat += len }
        }
    }

    static func deleteSection(_ t: inout Track, from start: Double, to end: Double) {
        let len = end - start
        guard len > 0 else { return }
        cutAll(&t, at: start)
        cutAll(&t, at: end)
        t.regions.removeAll { $0.startBeats >= start - 1e-9 && $0.endBeats <= end + 1e-9 }
        for i in t.regions.indices where t.regions[i].startBeats >= end - 1e-9 { t.regions[i].startBeats -= len }
        for k in t.automation.indices {
            t.automation[k].points.removeAll { $0.beat > start && $0.beat < end }
            for j in t.automation[k].points.indices where t.automation[k].points[j].beat >= end { t.automation[k].points[j].beat -= len }
        }
    }
}
