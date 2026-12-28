// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The audio editor's model and commands
//
// The Editor pane (E) on an audio track shows that track's regions large, with their
// waveforms. Its toolbar works like a pro tablet DAW's audio track editor:
//
//   Tools      Select (enters Select mode) · Trim (move / trim edges) · Loop · Split ·
//              Stretch (time-stretch, pitch kept) · Copy (drag makes a copy)
//   Select     Selection ▾ (Select All, …Following, …Inside Cycle, Deselect All) ·
//              Functions ▾ (Edit, Cycle, Takes and Folders, Name and Color, Stem Splitter,
//              Move, Trim, Split, Chords, Normalize Region Gain, Tempo) · Cut · Copy ·
//              Paste · Delete
//
// Every command goes through the session's edit funnel (one undo step each). Positions are
// snapped to the editor's own grid (`AudioEditorModel.snap`, default Line = follows zoom).

enum AudioEditorTool: String, CaseIterable {
    case trim = "Trim", loop = "Loop", split = "Split", stretch = "Stretch", copy = "Copy", fade = "Fade"
    /// Clip Gain, as in the Tracks area: drag up / down on a region to raise or lower its gain.
    case gain = "Clip Gain"
    case eraser = "Eraser"
    var symbol: String {
        switch self {
        case .fade: return "chart.line.downtrend.xyaxis"
        case .trim: return "arrow.right.to.line.compact"
        case .loop: return "arrow.triangle.2.circlepath"
        case .split: return "scissors"
        case .stretch: return "arrow.left.and.right.square"
        case .copy: return "doc.on.doc"
        case .gain: return EditTool.gain.symbol
        case .eraser: return EditTool.eraser.symbol
        }
    }
}

extension AudioEditorTool {
    /// The same tool in the tool pie: Trim is the editor's Pointer (move and trim), Split is the
    /// Scissors. Select mode is the pie's Marquee (AudioEditorModel.pieTool).
    var editTool: EditTool {
        switch self {
        case .trim: return .pointer
        case .split: return .scissors
        case .loop: return .loop
        case .stretch: return .stretch
        case .copy: return .copy
        case .fade: return .fade
        case .gain: return .gain
        case .eraser: return .eraser
        }
    }
    /// The audio editor tool for a pie slice (nil for Marquee, which is Select mode, and Pencil).
    init?(_ t: EditTool) {
        switch t {
        case .pointer: self = .trim
        case .scissors: self = .split
        case .loop: self = .loop
        case .stretch: self = .stretch
        case .copy: self = .copy
        case .fade: self = .fade
        case .gain: self = .gain
        case .eraser: self = .eraser
        case .marquee, .pencil, .paint, .stamp: return nil
        }
    }
}

final class AudioEditorModel: ObservableObject {
    /// The tool in the tool row (Trim is the primary tool). The pointer takes its shape.
    @Published var tool: AudioEditorTool = .trim { didSet { if tool != oldValue { ToolCursor.refresh() } } }
    /// Select mode: the toolbar shows Selection / Functions / Cut / Copy / Paste / Delete and
    /// taps toggle regions in the selection; a drag draws a time range.
    @Published var selectMode = false { didSet { if selectMode != oldValue { ToolCursor.refresh() } } }

    /// The editor's tool as a pie slice: Select mode is the Marquee.
    var pieTool: EditTool { selectMode ? .marquee : tool.editTool }
    /// A pick in the tool pie: Marquee enters Select mode, any other tool leaves it.
    func setPieTool(_ t: EditTool) {
        if t == .marquee { selectMode = true; return }
        guard let a = AudioEditorTool(t) else { return }
        selectMode = false; range = nil
        tool = a
    }
    @Published var selection: Set<UUID> = []
    /// A time range drawn in Select mode (song beats); Cut / Copy / Delete act on it first.
    @Published var range: ClosedRange<Double>? = nil
    /// Region view (false) or the track's automation under the waveform (true).
    @Published var showAutomation = false
    /// Flex (the Flex key, ⌘F) and its mode: Flex Pitch shows the track's notes instead of the
    /// waveform; a Flex Time mode keeps the waveform (Model/FlexPitch.swift).
    @Published var flexOn = false
    @Published var flexMode: FlexEditorMode = .pitch
    /// The editor shows notes (Flex on, mode Flex Pitch).
    var showsFlexPitch: Bool { flexOn && flexMode.showsNotes }
    /// The zoom and scroll live in their own box (`AEViewBox`): only the ruler, the lane, its
    /// grid, the playhead and the automation lane watch it, so a scroll or zoom step never
    /// redraws the toolbar or the rest of the editor.
    let view = AEViewBox()
    var pointsPerBeat: Double {
        get { view.pointsPerBeat }
        set { if newValue != view.pointsPerBeat { view.pointsPerBeat = newValue } }
    }
    var scrollBeats: Double {
        get { view.scrollBeats }
        set { if newValue != view.scrollBeats { view.scrollBeats = newValue } }
    }
    /// Vertical waveform zoom (1 = full scale fits the lane).
    @Published var waveZoom: Double = 1
    @Published var follow = true
    /// A hand scroll while playing holds Follow off for a moment, then it catches the playhead again.
    let followPause = FollowPause()
    /// Two or more fingers are on the editor: a scroll or pinch zoom, so one-finger edits stand aside.
    @Published var twoFingers = false
    @Published var snap: SnapValue = SnapValue.smartDefault
    /// Amplitude scale in percent (standard 100 … −100) or dBFS.
    @Published var scaleInDecibels = false
    /// The editor's clipboard: regions with their start relative to the first one.
    @Published var clipboard: [Region] = []
    /// Which track the editor last showed (selection is cleared when it changes).
    var trackID: UUID? = nil

    static let minPointsPerBeat = 4.0, maxPointsPerBeat = 4000.0

    /// The grid line the editor draws at its zoom (the same rule as the Tracks area's).
    func lineBeats(beatsPerBar: Double) -> Double { ZoomGrid.lineBeats(pointsPerBeat: pointsPerBeat, beatsPerBar: beatsPerBar) }

    /// Snap in beats: Line / Cell follow the zoom (Bar → 1/2 → 1/4 … as you pinch in), like the
    /// arrangement; a fixed snap keeps its value.
    /// `main` is the Tracks area's snap, which Main follows.
    func snapBeats(beatsPerBar: Double, main: SnapValue = .line) -> Double {
        snap.resolved(main: main).beats(beatsPerBar: beatsPerBar, lineBeats: lineBeats(beatsPerBar: beatsPerBar))
    }

    /// Zoom time by `factor`, keeping the beat under `anchorX` (points from the lane's left
    /// edge) where it is; nothing else moves the view, so the waveform stays locked to its bars.
    func zoom(by factor: Double, anchorX: Double = 0) {
        let old = pointsPerBeat
        pointsPerBeat = min(max(old * factor, Self.minPointsPerBeat), Self.maxPointsPerBeat)
        scrollBeats = ZoomAnchor.scroll(scroll: scrollBeats, anchor: anchorX, oldScale: old, newScale: pointsPerBeat)
    }

    func focus(on trackID: UUID) {
        guard self.trackID != trackID else { return }
        self.trackID = trackID
        selection = []
        range = nil
    }
}

/// The audio editor's zoom (points per beat) and scroll (first beat on screen).
final class AEViewBox: ObservableObject {
    @Published var pointsPerBeat: Double = 120
    @Published var scrollBeats: Double = 0
}

/// Normalize Audio's rule (pure, checked on Linux by tools/normalize/check.sh).
enum NormalizeAudio {
    /// The region gain (dB) that brings a clip peaking at `peak` (linear, 0…1+) to
    /// `targetDecibels`; nil for silence. Capped at +48 dB like the gain control.
    static func gain(peak: Float, targetDecibels: Double) -> Double? {
        guard peak > 1e-6, peak.isFinite else { return nil }
        return min(48, targetDecibels - 20 * log10(Double(peak)))
    }
}

extension Session {
    // MARK: Snap and helpers

    /// Snap a song beat to the audio editor's grid.
    func audioSnap(_ beat: Double) -> Double {
        audioSnapValue.place(beat, grid: audioEditor.snapBeats(beatsPerBar: beatsPerBar, main: arrangeSnap))
    }

    /// The audio editor's snap with Main resolved to the Tracks area's.
    var audioSnapValue: SnapValue { audioEditor.snap.resolved(main: arrangeSnap) }

    /// The regions a command acts on: the selection, else the selected region on the track.
    func audioTargets(_ trackID: UUID) -> [Region] {
        guard let t = project.track(trackID) else { return [] }
        let sel = audioEditor.selection
        let picked = t.sortedRegions.filter { sel.contains($0.id) }
        if !picked.isEmpty { return picked }
        if let id = selectedRegionID, let r = t.region(id) { return [r] }
        return []
    }

    private func audioCommit(_ commit: Bool, _ label: String, _ change: (inout Project) -> Void) {
        if commit { edit(label, change) } else { liveEdit(change) }
    }

    // MARK: Selection menu

    func audioSelectAll(_ trackID: UUID) {
        audioEditor.selection = Set(project.track(trackID)?.regions.map(\.id) ?? [])
        audioEditor.range = nil
    }

    /// Select All Following of Same Track: every region starting at or after the selected
    /// region (or the playhead when nothing is selected).
    func audioSelectFollowingSameTrack(_ trackID: UUID) {
        let from = audioTargets(trackID).map(\.startBeats).min() ?? playheadBeats
        audioEditor.selection = Set(project.track(trackID)?.regions.filter { $0.startBeats >= from - 1e-9 }.map(\.id) ?? [])
        audioEditor.range = nil
    }

    /// Select All Following: every region on the track from the playhead on.
    func audioSelectFollowing(_ trackID: UUID) {
        let from = playheadBeats
        audioEditor.selection = Set(project.track(trackID)?.regions.filter { $0.endBeats > from + 1e-9 }.map(\.id) ?? [])
        audioEditor.range = nil
    }

    func audioSelectInsideCycle(_ trackID: UUID) {
        let tr = project.transport
        audioEditor.selection = Set(project.track(trackID)?.regions
            .filter { $0.startBeats >= tr.loopStartBeats - 1e-9 && $0.endBeats <= tr.loopEndBeats + 1e-9 }.map(\.id) ?? [])
        audioEditor.range = nil
    }

    func audioDeselectAll() {
        audioEditor.selection = []
        audioEditor.range = nil
        selectedRegionID = nil
    }

    // MARK: Cut / Copy / Paste / Delete

    /// Range first: the regions cut at the range's edges so the section stands alone, and the
    /// pieces inside it. Else the selected regions. `mutate` false (Copy) cuts a scratch copy
    /// only; true cuts the track as a live step, so the command that follows is one undo.
    private func audioOperands(_ trackID: UUID, mutate: Bool) -> [Region] {
        if let r = audioEditor.range, r.upperBound > r.lowerBound, var scratch = project.track(trackID) {
            let inside: (Track) -> [Region] = { t in t.sortedRegions.filter { $0.startBeats >= r.lowerBound - 1e-6 && $0.endBeats <= r.upperBound + 1e-6 } }
            if !mutate {
                scratch.split(at: r.lowerBound); scratch.split(at: r.upperBound)
                return inside(scratch)
            }
            liveEdit { p in p.update(trackID) { t in t.split(at: r.lowerBound); t.split(at: r.upperBound) } }
            return project.track(trackID).map(inside) ?? []
        }
        return audioTargets(trackID)
    }

    func audioCopy(_ trackID: UUID) {
        let parts = audioOperands(trackID, mutate: false)
        guard let first = parts.first else { flash("NOTHING SELECTED"); return }
        audioEditor.clipboard = parts.map { var r = $0; r.startBeats -= first.startBeats; return r }
        if parts.count == 1 { copyRegionToClipboard(parts[0].id, trackID: trackID) }      // the Tracks area pastes it too
        lastCopySource = .audioEditor
        flash(parts.count == 1 ? "COPIED \(parts[0].name.uppercased())" : "COPIED \(parts.count) REGIONS")
    }

    func audioCut(_ trackID: UUID) {
        let parts = audioOperands(trackID, mutate: true)
        guard let first = parts.first else { flash("NOTHING SELECTED"); return }
        audioEditor.clipboard = parts.map { var r = $0; r.startBeats -= first.startBeats; return r }
        lastCopySource = .audioEditor
        let ids = Set(parts.map(\.id))
        edit(parts.count == 1 ? "Cut region" : "Cut \(parts.count) regions") { $0.update(trackID) { $0.regions.removeAll { ids.contains($0.id) } } }
        audioEditor.selection = []
        audioEditor.range = nil
        if let s = selectedRegionID, ids.contains(s) { selectedRegionID = nil }
        flash(parts.count == 1 ? "CUT \(parts[0].name.uppercased())" : "CUT \(parts.count) REGIONS")
    }

    /// Paste at the playhead (snapped), keeping the copied regions' spacing; the pasted
    /// regions become the selection.
    func audioPaste(_ trackID: UUID, atBeat: Double? = nil) {
        guard !audioEditor.clipboard.isEmpty else { flash("NOTHING TO PASTE"); return }
        guard project.track(trackID)?.kind == .audio else { return }
        let at = audioSnap(atBeat ?? playheadBeats)
        let pasted: [Region] = audioEditor.clipboard.map { c in
            var r = c
            r.id = UUID()
            r.startBeats = at + c.startBeats
            return r
        }
        edit(pasted.count == 1 ? "Paste region" : "Paste \(pasted.count) regions") { $0.update(trackID) { $0.regions.append(contentsOf: pasted) } }
        audioEditor.selection = Set(pasted.map(\.id))
        audioEditor.range = nil
        selectedRegionID = pasted.first?.id
        growSong(to: pasted.map(\.endBeats).max() ?? at)
    }

    func audioDelete(_ trackID: UUID) {
        let parts = audioOperands(trackID, mutate: true)
        guard !parts.isEmpty else { flash("NOTHING SELECTED"); return }
        let ids = Set(parts.map(\.id))
        edit(parts.count == 1 ? "Delete region" : "Delete \(parts.count) regions") { $0.update(trackID) { $0.regions.removeAll { ids.contains($0.id) } } }
        audioEditor.selection = []
        audioEditor.range = nil
        if let s = selectedRegionID, ids.contains(s) { selectedRegionID = nil }
    }

    // MARK: Tools (drag edits; `commit` false while the finger moves)

    /// Trim tool, middle: move the selected regions together by `delta` beats (snapped).
    func audioMove(_ originals: [Region], trackID: UUID, by delta: Double, commit: Bool) {
        guard let lead = originals.first else { return }
        let newLead = audioSnap(lead.startBeats + delta)
        let d = max(newLead - lead.startBeats, -(originals.map(\.startBeats).min() ?? 0))
        let starts = Dictionary(uniqueKeysWithValues: originals.map { ($0.id, $0.startBeats + d) })
        audioCommit(commit, originals.count == 1 ? "Move region" : "Move regions") { p in
            p.update(trackID) { t in for i in t.regions.indices { if let s = starts[t.regions[i].id] { t.regions[i].startBeats = s } } }
        }
        if commit { growSong(to: originals.map(\.endBeats).max().map { $0 + d } ?? 0) }
    }

    /// Trim tool, edges: the content stays where it is (an audio region cannot reach before
    /// its file's start).
    func audioTrim(_ original: Region, trackID: UUID, leftTo: Double? = nil, rightTo: Double? = nil, commit: Bool) {
        var r = original
        if r.looped { r.loopLengthBeats = r.audioLoopPeriod }
        if let x = leftTo.map({ commit ? audioSnap($0) : $0 }) {
            let earliest = original.looped ? 0 : original.startBeats - original.offsetBeats
            let newStart = min(max(x, earliest, 0), original.endBeats - Region.minimumPieceBeats)
            let delta = newStart - original.startBeats
            r.startBeats = newStart
            r.lengthBeats = original.lengthBeats - delta
            r.advanceContentOffset(by: delta)
            if !r.looped { r.offsetBeats = max(0, r.offsetBeats) }
            r.fadeInBeats = min(r.fadeInBeats, r.lengthBeats)
        }
        if let x = rightTo.map({ commit ? audioSnap($0) : $0 }) {
            var end = max(x, r.startBeats + Region.minimumPieceBeats)
            if !r.looped, let len = audioContentBeats(r) { end = min(end, r.startBeats - r.offsetBeats + len) }   // not past the file's end
            r.lengthBeats = end - r.startBeats
            r.fadeOutBeats = min(r.fadeOutBeats, r.lengthBeats)
        }
        let new = r
        audioCommit(commit, "Trim region") { $0.update(trackID) { $0.update(region: original.id) { $0 = new } } }
        if commit { growSong(to: new.endBeats) }
    }

    /// Loop tool: drag right from the region; its content repeats to fill the new length.
    func audioLoop(_ original: Region, trackID: UUID, rightTo: Double, commit: Bool) {
        var r = original
        r.setLooping(true)
        r.loopLengthBeats = r.audioLoopPeriod
        r.lengthBeats = max(Region.minimumPieceBeats, audioSnap(rightTo) - r.startBeats)
        let new = r
        audioCommit(commit, "Loop region") { $0.update(trackID) { $0.update(region: original.id) { $0 = new } } }
        if commit { growSong(to: new.endBeats) }
    }

    /// Split tool: cut the region under `beat` there (snapped).
    func audioSplit(_ trackID: UUID, at beat: Double) {
        let cut = zeroCrossingCut(audioSnap(beat), trackID: trackID)
        edit("Split region") { $0.update(trackID) { $0.split(at: cut) } }
    }

    /// Copy tool: a copy of the dragged regions lands `delta` beats away; the originals stay.
    func audioCopyDrag(_ originals: [Region], trackID: UUID, by delta: Double) {
        guard let lead = originals.first else { return }
        let d = max(audioSnap(lead.startBeats + delta) - lead.startBeats, -(originals.map(\.startBeats).min() ?? 0))
        let copies = originals.map { o -> Region in var c = o; c.id = UUID(); c.startBeats = o.startBeats + d; return c }
        edit(copies.count == 1 ? "Copy region" : "Copy regions") { $0.update(trackID) { $0.regions.append(contentsOf: copies) } }
        audioEditor.selection = Set(copies.map(\.id))
        selectedRegionID = copies.first?.id
        growSong(to: copies.map(\.endBeats).max() ?? 0)
    }

    /// The length of the region's audio file in song beats (at the project tempo, or through
    /// its Follow Tempo map).
    func audioContentBeats(_ r: Region) -> Double? {
        guard r.kind == .audio, let clipID = r.audioClipID, let b = engine.clips.buffer(for: clipID) else { return nil }
        return r.flexMap(projectTempo: project.tempo).beat(atSeconds: Double(b.frames) / max(engine.sampleRate, 1))
    }

    /// Stretch tool: the region becomes `newLength` beats long and its audio is time-stretched
    /// (pitch kept) to fit, from the original file, offline. Start stays put.
    func audioStretch(_ original: Region, trackID: UUID, toLength newLength: Double) {
        guard newLength > Region.minimumPieceBeats, abs(newLength - original.lengthBeats) > 1e-6 else { return }
        guard !original.isTakeFolder else { flash("FLATTEN THE TAKE FOLDER BEFORE STRETCHING"); return }
        guard let clipID = original.audioClipID, let current = project.audioClips.first(where: { $0.id == clipID }) else {
            flash("STRETCH: THIS REGION HAS NO AUDIO"); return
        }
        let f = newLength / original.lengthBeats
        guard f > 1.0 / 32, f < 32 else { flash("STRETCH: TOO FAR (×1/32 … ×32)"); return }
        // Stretch from the file this one came from, so stretches never stack up artefacts.
        let source = current.stretchedFrom.flatMap { id in project.audioClips.first { $0.id == id } } ?? current
        let sourceToCurrent = current.seconds / max(source.seconds, 1e-9)        // how far `current` is already stretched
        let total = sourceToCurrent * f
        let newID = UUID()
        let fileName = "\(newID.uuidString).wav"
        let sourceURL = clipFileURL(source)
        let destURL = store.audioFolder.appendingPathComponent(fileName)
        analyzingClipIDs.insert(clipID)
        flash(String(format: "STRETCHING ×%.2f…", f))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try TimeStretch.render(sourceURL, to: destURL, rate: 1 / total, mode: original.stretchMode,
                                                         transients: source.transients) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.analyzingClipIDs.remove(clipID)
                guard case .success(let info) = result, info.frames > 0 else {
                    try? FileManager.default.removeItem(at: destURL)
                    self.flash("TIME-STRETCH FAILED"); return
                }
                guard self.project.track(trackID)?.region(original.id) != nil else { try? FileManager.default.removeItem(at: destURL); return }
                var clip = AudioClip(id: newID, name: source.name + String(format: " ×%.2f", total), fileName: fileName,
                                     sampleRate: info.sampleRate, frames: info.frames, channels: info.channels,
                                     detectedTempo: source.detectedTempo.map { $0 / total }, detectedKey: source.detectedKey,
                                     detectedPitch: source.detectedPitch,
                                     stretchedFrom: source.id)
                clip.transients = source.transients.map { $0.map { $0 * total } }
                clip.transientSensitivity = source.transientSensitivity
                clip.masterPitchBakedSemitones = source.masterPitchBakedSemitones
                clip.masterPitchDrum = source.masterPitchDrum
                clip.stemOrigin = source.effectiveStemOrigin
                self.edit("Time-stretch region") { p in
                    p.audioClips.append(clip)
                    p.update(trackID) { t in
                        t.update(region: original.id) { r in
                            r.audioClipID = newID
                            r.lengthBeats = newLength
                            r.offsetBeats = original.offsetBeats * f
                            r.audioLoopAnchorBeats = original.audioLoopAnchorBeats.map { $0 * f }
                            r.loopLengthBeats = original.loopLengthBeats * f
                            r.fadeInBeats = original.fadeInBeats * f
                            r.fadeOutBeats = original.fadeOutBeats * f
                            // Follow Tempo: warp markers keep their moments (now `f` further into the new file).
                            r.warpMarkers = original.warpMarkers.map { WarpMarker(sourceSeconds: $0.sourceSeconds * f, beat: $0.beat * f) }
                        }
                    }
                }
                self.growSong(to: original.startBeats + newLength)
                self.flash(String(format: "STRETCHED ×%.2f", f))
            }
        }
    }

    // MARK: Functions menu

    func audioDuplicate(_ trackID: UUID) {
        let parts = audioTargets(trackID)
        guard let first = parts.first, let end = parts.map(\.endBeats).max() else { flash("NOTHING SELECTED"); return }
        audioCopyDrag(parts, trackID: trackID, by: end - first.startBeats)
    }

    /// Repeat: `times` copies, one after another, after the selection.
    func audioRepeat(_ trackID: UUID, times: Int) {
        let parts = audioTargets(trackID)
        guard let first = parts.first, let end = parts.map(\.endBeats).max(), times > 0 else { flash("NOTHING SELECTED"); return }
        let span = end - first.startBeats
        var copies: [Region] = []
        for k in 1...times { for o in parts { var c = o; c.id = UUID(); c.startBeats = o.startBeats + span * Double(k); copies.append(c) } }
        edit("Repeat regions") { $0.update(trackID) { $0.regions.append(contentsOf: copies) } }
        growSong(to: copies.map(\.endBeats).max() ?? 0)
        flash("REPEATED ×\(times)")
    }

    func audioSetMuted(_ trackID: UUID, _ muted: Bool) {
        let ids = Set(audioTargets(trackID).map(\.id))
        guard !ids.isEmpty else { flash("NOTHING SELECTED"); return }
        edit(muted ? "Mute regions" : "Unmute regions") { $0.update(trackID) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].muted = muted } } }
    }

    func audioSetLooped(_ trackID: UUID, _ looped: Bool) {
        let ids = Set(audioTargets(trackID).map(\.id))
        guard !ids.isEmpty else { flash("NOTHING SELECTED"); return }
        edit(looped ? "Loop on" : "Loop off") { $0.update(trackID) { t in
            for i in t.regions.indices where ids.contains(t.regions[i].id) {
                t.regions[i].setLooping(looped)
            }
        } }
    }

    /// Join the selected regions into one (rendered), through the Tracks area's Join.
    func audioJoin(_ trackID: UUID) {
        let parts = audioTargets(trackID)
        guard parts.count >= 2, let a = parts.map(\.startBeats).min(), let b = parts.map(\.endBeats).max() else {
            flash("SELECT TWO OR MORE REGIONS TO JOIN"); return
        }
        tracksMarquee = MarqueeRange(tracks: [trackID], start: a, end: b)
        joinRegions(trackID: trackID)
        tracksMarquee = nil
        audioEditor.selection = []
    }

    /// Cycle › Set Cycle to Selection (the range, else the selected regions' span).
    func audioCycleToSelection(_ trackID: UUID) {
        let span: (Double, Double)?
        if let r = audioEditor.range { span = (r.lowerBound, r.upperBound) }
        else {
            let parts = audioTargets(trackID)
            span = parts.isEmpty ? nil : (parts.map(\.startBeats).min()!, parts.map(\.endBeats).max()!)
        }
        guard let s = span, s.1 > s.0 else { flash("NOTHING SELECTED"); return }
        let a = s.0, b = s.1
        edit("Cycle to selection") { $0.transport.loopStartBeats = a; $0.transport.loopEndBeats = b; $0.transport.loopEnabled = true }
        flash("CYCLE SET")
    }

    func audioRename(_ trackID: UUID, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        let ids = Set(audioTargets(trackID).map(\.id))
        guard !n.isEmpty, !ids.isEmpty else { return }
        edit("Rename regions") { $0.update(trackID) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].name = n } } }
    }

    func audioNameByTrack(_ trackID: UUID) {
        guard let name = project.track(trackID)?.name else { return }
        let ids = Set(audioTargets(trackID).map(\.id))
        guard !ids.isEmpty else { flash("NOTHING SELECTED"); return }
        edit("Name regions by track") { $0.update(trackID) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].name = name } } }
    }

    func audioSetColor(_ trackID: UUID, _ color: TrackColor?) {
        let ids = Set(audioTargets(trackID).map(\.id))
        guard !ids.isEmpty else { flash("NOTHING SELECTED"); return }
        edit("Region color") { $0.update(trackID) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].color = color } } }
    }

    /// Move › To Playhead: the first selected region starts at the playhead; the rest follow.
    func audioMoveToPlayhead(_ trackID: UUID) {
        let parts = audioTargets(trackID)
        guard let first = parts.first else { flash("NOTHING SELECTED"); return }
        audioMove(parts, trackID: trackID, by: playheadBeats - first.startBeats, commit: true)
    }

    func audioNudge(_ trackID: UUID, beats: Double) {
        let parts = audioTargets(trackID)
        guard !parts.isEmpty else { flash("NOTHING SELECTED"); return }
        let lead = parts.map(\.startBeats).min() ?? 0
        let d = max(beats, -lead)
        let ids = Set(parts.map(\.id))
        edit("Nudge regions") { $0.update(trackID) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].startBeats += d } } }
    }

    func audioTrimStartToPlayhead(_ trackID: UUID) {
        let ph = playheadBeats
        for r in audioTargets(trackID) where r.startBeats < ph && r.endBeats > ph {
            if let cur = project.track(trackID)?.region(r.id) { audioTrimExact(cur, trackID: trackID, leftTo: ph) }
        }
    }

    func audioTrimEndToPlayhead(_ trackID: UUID) {
        let ph = playheadBeats
        for r in audioTargets(trackID) where r.startBeats < ph && r.endBeats > ph {
            if let cur = project.track(trackID)?.region(r.id) { audioTrimExact(cur, trackID: trackID, rightTo: ph) }
        }
    }

    /// Trim to an exact beat (menu commands use the playhead as it is, not the snap).
    private func audioTrimExact(_ r: Region, trackID: UUID, leftTo: Double? = nil, rightTo: Double? = nil) {
        edit("Trim region") { p in p.update(trackID) { t in t.update(region: r.id) { x in
            if let l = leftTo { let d = l - x.startBeats; x.startBeats = l; x.lengthBeats -= d; x.advanceContentOffset(by: d); x.fadeInBeats = min(x.fadeInBeats, x.lengthBeats) }
            if let e = rightTo { x.lengthBeats = e - x.startBeats; x.fadeOutBeats = min(x.fadeOutBeats, x.lengthBeats) }
        } } }
    }

    /// Trim › Remove Overlaps: each region ends where the next one starts.
    func audioRemoveOverlaps(_ trackID: UUID) {
        guard let t = project.track(trackID) else { return }
        let sorted = t.sortedRegions
        var ends: [UUID: Double] = [:]
        for (a, b) in zip(sorted, sorted.dropFirst()) where a.endBeats > b.startBeats + 1e-9 && b.startBeats > a.startBeats + Region.minimumPieceBeats {
            ends[a.id] = b.startBeats
        }
        guard !ends.isEmpty else { flash("NO OVERLAPS"); return }
        edit("Remove overlaps") { $0.update(trackID) { t in for i in t.regions.indices { if let e = ends[t.regions[i].id] {
            t.regions[i].lengthBeats = e - t.regions[i].startBeats
            t.regions[i].fadeOutBeats = min(t.regions[i].fadeOutBeats, t.regions[i].lengthBeats)
        } } } }
        flash("REMOVED \(ends.count) OVERLAP\(ends.count == 1 ? "" : "S")")
    }

    func audioSplitAtPlayhead(_ trackID: UUID) {
        let ph = playheadBeats
        guard project.track(trackID)?.regions.contains(where: { $0.startBeats < ph && $0.endBeats > ph }) == true else { flash("NO REGION UNDER THE PLAYHEAD"); return }
        let cut = zeroCrossingCut(ph, trackID: trackID)
        edit("Split at playhead") { $0.update(trackID) { $0.split(at: cut) } }
    }

    func audioSplitAtLocators(_ trackID: UUID) {
        let tr = project.transport
        guard tr.loopEndBeats > tr.loopStartBeats else { return }
        let a = zeroCrossingCut(tr.loopStartBeats, trackID: trackID), b = zeroCrossingCut(tr.loopEndBeats, trackID: trackID)
        edit("Split at locators") { $0.update(trackID) { t in t.split(at: a); t.split(at: b) } }
    }

    func audioSplitAtRange(_ trackID: UUID) {
        guard let r = audioEditor.range else { flash("DRAW A RANGE IN SELECT MODE FIRST"); return }
        let a = zeroCrossingCut(r.lowerBound, trackID: trackID), b = zeroCrossingCut(r.upperBound, trackID: trackID)
        edit("Split at selection") { $0.update(trackID) { t in t.split(at: a); t.split(at: b) } }
        audioEditor.selection = Set(project.track(trackID)?.regions.filter { $0.startBeats >= r.lowerBound - 1e-6 && $0.endBeats <= r.upperBound + 1e-6 }.map(\.id) ?? [])
        audioEditor.range = nil
    }

    /// The loudest sample (0…1, either channel) a region plays, before its gain and fades.
    func audioPeak(of r: Region) -> Float? {
        guard r.kind == .audio, let b = engine.playBuffer(for: r), b.frames > 0 else { return nil }
        let fpb = engine.sampleRate * 60 / max(project.tempo, 1)
        let start = Int(r.offsetBeats * fpb)
        let count = AudioEngine.frame(atBeat: r.endBeats, framesPerBeat: fpb) - AudioEngine.frame(atBeat: r.startBeats, framesPerBeat: fpb)
        let period = r.looped ? AudioLoopWindow.periodFrames(beats: r.audioLoopPeriod, framesPerBeat: fpb) : nil
        let window = AudioLoopWindow(offset: Int64(start), anchor: Int64(r.audioLoopAnchor * fpb), period: period, frames: Int64(b.frames))
        var peak: Float = 0
        var k: Int64 = 0
        let limit = min(count, period ?? count)
        while k < limit {
            let run = window.run(at: k, remaining: limit - k)
            if let source = run.source {
                for i in Int(source)..<Int(source + run.count) { peak = max(peak, abs(b.left[i]), abs(b.right[i])) }
            }
            k += run.count
        }
        return peak
    }

    /// Normalize Region Gain: each region's gain so its loudest sample reaches `targetDecibels`.
    func audioNormalize(_ trackID: UUID, targetDecibels: Double) {
        let parts = audioTargets(trackID)
        guard !parts.isEmpty else { flash("NOTHING SELECTED"); return }
        var gains: [UUID: Double] = [:]
        for r in parts { if let p = audioPeak(of: r), p > 1e-6 { gains[r.id] = min(48, targetDecibels - Gain.decibels(fromLinear: Double(p))) } }
        guard !gains.isEmpty else { flash("SILENT: NOTHING TO NORMALIZE"); return }
        edit("Normalize region gain") { $0.update(trackID) { t in for i in t.regions.indices { if let g = gains[t.regions[i].id] { t.regions[i].gainDecibels = g } } } }
        if gains.count == 1, let g = gains.values.first { flash(String(format: "REGION GAIN %+.1f dB", g)) }
        else { flash("NORMALIZED \(gains.count) REGIONS") }
    }

    /// Normalize Audio (an audio clip's menu in the Tracks area): the clip's gain so its loudest
    /// sample reaches `targetDecibels`; with several clips selected (the clicked one among them),
    /// every selected audio clip, on any track. Non-destructive (region gain), one undo step.
    func normalizeAudio(regionID: UUID, trackID: UUID, targetDecibels: Double = 0) {
        let targets = audioMenuTargets(regionID: regionID, trackID: trackID)
        guard !targets.isEmpty else { flash("NO AUDIO CLIP TO NORMALIZE"); return }
        var gains: [UUID: Double] = [:]
        for (_, r) in targets {
            if let p = audioPeak(of: r), let g = NormalizeAudio.gain(peak: p, targetDecibels: targetDecibels) { gains[r.id] = g }
        }
        guard !gains.isEmpty else { flash("SILENT: NOTHING TO NORMALIZE"); return }
        let trackIDs = Set(targets.map(\.track))
        edit(gains.count == 1 ? "Normalize Audio" : "Normalize \(gains.count) Clips") { p in
            for id in trackIDs { p.update(id) { t in for i in t.regions.indices { if let g = gains[t.regions[i].id] { t.regions[i].gainDecibels = g } } } }
        }
        if gains.count == 1, let g = gains.values.first { flash(String(format: "NORMALIZED · CLIP GAIN %+.1f dB", g)) }
        else { flash("NORMALIZED \(gains.count) CLIPS") }
    }

    func audioResetGain(_ trackID: UUID) {
        let ids = Set(audioTargets(trackID).map(\.id))
        guard !ids.isEmpty else { flash("NOTHING SELECTED"); return }
        edit("Reset region gain") { $0.update(trackID) { t in for i in t.regions.indices where ids.contains(t.regions[i].id) { t.regions[i].gainDecibels = 0 } } }
    }
}
