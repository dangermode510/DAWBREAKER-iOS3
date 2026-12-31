// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - The audio editor (E on an audio track)
//
// The track's regions shown large: a bar ruler with the cycle range, each region's name band,
// and its waveform split into left / right channels with an amplitude scale (100 … −100 % or
// dBFS). The waveform shows the region as it plays: trim, loop, gain and fades included.
//
// Toolbar, left to right:
//   ▭ / ⌇           region view / the track's automation under the waveform
//   ⬚ Select        enters Select mode (below)
//   Trim            drag a region to move it (the selection moves together), drag an edge to trim
//   Loop            drag right from a region: its audio repeats to fill
//   Split           tap to cut there; hold and slide to place the cut, let go to cut
//   Stretch         drag a region's end: its audio is time-stretched to the new length (pitch kept)
//   Copy            drag a region: a copy lands where you let go
//   Fade            drag in a region's left half: fade-in; right half: fade-out
// Hold ⌘ (or touch and hold with two fingers) for the tool pie: the tool picked there becomes
// the pointer (Pointer = Trim, Marquee = Select mode, Scissors = Split), shaped like the tool.
//   Snap            the editor's own grid (Line follows the zoom: 1/16 → 1/32 as you zoom in)
//   →|              Follow Playhead: pages with the playhead while playing (saved with the song)
//   …               zoom, waveform zoom, follow playhead, amplitude scale
//   ═               editor full screen (tap again to bring every window back)
//   Flex · mode     Flex on / off (⌘F) and its mode: Flex Pitch shows the track's recordings as
//                   notes to edit (Model/FlexPitch.swift, Editors/TuneNoteEditorView.swift); a
//                   Flex Time mode keeps the waveform and sets the regions' Stretch Mode. The
//                   menu also has Create MIDI Track from Flex Pitch Data.
// Select mode:      ⬚ Select (tap to leave) · Selection ▾ · Functions ▾ · Cut · Copy · Paste · Delete
//                   tap regions to add / remove them; drag across the waveform for a time range.
// Two fingers scroll; pinch horizontally to zoom time, vertically to zoom the waveform. The
// zoom stays around the fingers (trackpad: the pointer; ⇧-pinch = waveform), the grid and the
// Line / Cell snap follow it as in the Tracks area, and a finger that started an edit before
// the second one landed has that edit taken back.

struct AudioEditorView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let trackID: UUID
    @ObservedObject var model: AudioEditorModel
    @EnvironmentObject var session: Session

    @State private var renameText = ""
    @State private var showRename = false
    @State private var showNormalize = false
    @State private var showImporter = false
    @State private var laneWidth: CGFloat = 800
    /// Trackpad pinch: the last scale, the pointer (the zoom's anchor) and who owns the pinch.
    @State private var trackpadScale: CGFloat? = nil
    @State private var pointer = PointerSpot()
    @State private var pinchOwner = PinchOwner()

    static let rulerHeight: CGFloat = 28
    static let scaleWidth: CGFloat = 46
    static let nameBand: CGFloat = 18

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        VStack(spacing: 0) {
            toolbar
            if let track = session.project.track(trackID) {
                if model.showsFlexPitch {
                    // Flex Pitch: the track's notes, where the waveform view was.
                    TuneNoteEditorView(trackID: trackID).id(trackID)
                } else {
                    editorBody(track)
                }
            }
        }
        .background(Hardware.windowContent)
        .onAppear { arrive() }
        .onChange(of: trackID) { _ in arrive() }
        .alert("Region name", isPresented: $showRename) {
            TextField("Name", text: $renameText)
            Button("Rename") { session.audioRename(trackID, renameText) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Normalize Region Gain", isPresented: $showNormalize, titleVisibility: .visible) {
            Button("To 0 dBFS") { session.audioNormalize(trackID, targetDecibels: 0) }
            Button("To −1 dBFS") { session.audioNormalize(trackID, targetDecibels: -1) }
            Button("To −3 dBFS") { session.audioNormalize(trackID, targetDecibels: -3) }
            Button("To −6 dBFS") { session.audioNormalize(trackID, targetDecibels: -6) }
            Button("Reset Region Gain (0 dB)") { session.audioResetGain(trackID) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Sets each selected region's gain so its loudest peak reaches the level you pick. The audio file is not changed.") }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                let beat = session.playheadBeats
                // Brought down from iCloud off the main thread first (Model/FileLoading.swift).
                FileLoading.whenLocal([url], bookmark: nil) { ready in
                    if let url = ready.first { session.importAudio(from: url, trackID: trackID, atBeat: beat) }
                }
            }
        }
    }

    private func arrive() {
        let first = model.trackID != trackID
        model.focus(on: trackID)
        if first, let r = session.project.track(trackID)?.sortedRegions.first {
            model.scrollBeats = max(0, r.startBeats - 1)
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            toolbarRow.stillWhileKnobsTurn()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 44)
        .background(BrushedMetal(dark: true))
    }

    private var toolbarRow: some View {
        HStack(spacing: 8) {
            flexKeys
            if !model.showsFlexPitch {
                HStack(spacing: 2) {
                    key("rectangle", lit: !model.showAutomation) { model.showAutomation = false }
                    key("point.topleft.down.to.point.bottomright.curvepath", lit: model.showAutomation) { model.showAutomation.toggle() }
                }
                .padding(3).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
                if model.selectMode { selectRow } else { toolRow }
                snapMenu
            }
            // Follow Playhead (Catch): the editor pages with the playhead while playing.
            key("arrow.right.to.line", lit: model.follow) { model.follow.toggle() }
                .accessibilityLabel("Follow playhead")
                .accessibilityValue(model.follow ? "On" : "Off")
            moreMenu
            Button { session.toggleMaximize(.editor) } label: {
                VStack(spacing: 3) { Capsule().frame(width: 20, height: 2); Capsule().frame(width: 20, height: 2) }
                    .foregroundStyle(session.fullScreenDock == .editor ? Hardware.onAccent : Hardware.textPrimary)
                    .frame(width: 40, height: 30)
                    .background(RoundedRectangle(cornerRadius: 6).fill(session.fullScreenDock == .editor ? Hardware.accent : Hardware.rail))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Editor full screen")
        }
        .padding(.horizontal, 10)
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: 44)
    }

    /// Flex on / off and the mode menu (Flex Pitch, the Flex Time modes, Create MIDI Track).
    private var flexKeys: some View {
        HStack(spacing: 2) {
            key("waveform.path.ecg", lit: model.flexOn) { session.toggleAudioFlex(trackID) }
                .accessibilityLabel("Flex")
                .accessibilityValue(model.flexOn ? "On, \(model.flexMode.label)" : "Off")
            Menu {
                flexModeButton(.pitch)
                Section("Flex Time") {
                    ForEach(FlexEditorMode.timeModes) { flexModeButton($0) }
                }
                Divider()
                Button("Create MIDI Track from Flex Pitch Data") { session.createMIDITrackFromFlexPitch(trackID) }
            } label: { menuLabel(model.flexMode.short) }
            .accessibilityLabel("Flex mode: \(model.flexMode.label)")
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
    }

    private func flexModeButton(_ m: FlexEditorMode) -> some View {
        Button { session.setAudioFlexMode(m, trackID: trackID) } label: {
            if model.flexOn && model.flexMode == m { MenuCheckedLabel(m.label) } else { Text(m.label) }
        }
    }

    private var toolRow: some View {
        HStack(spacing: 2) {
            key("rectangle.dashed", lit: false) {
                model.selectMode = true
            }
            .accessibilityLabel("Select mode")
            ForEach(AudioEditorTool.allCases, id: \.self) { t in toolKey(t) }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
    }

    /// A tool key: the chosen tool shows its name next to its icon.
    private func toolKey(_ t: AudioEditorTool) -> some View {
        // Trim is the editor's Pointer and always what a click does; any other key picks the tool
        // ⌘ gives while held (R TOOLS, Session.setCmdTool), lit as the ⌘ tool.
        let effectiveGain = session.activeTool(.audioEditor) == .gain
        let on = t == .gain ? effectiveGain : (t == .trim ? model.tool == .trim : session.audioEditorCmdTool == t.editTool)
        return Button {
            if t == .gain { session.toggleClipGainTool(in: .audioEditor) }
            else { session.setCmdTool(t.editTool, window: .audioEditor) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: t.symbol).font(.system(size: 14, weight: .semibold))
                if on { Text(t.rawValue).font(.system(size: 14, weight: .medium)) }
            }
            .foregroundStyle(on ? Hardware.onAccent : Hardware.textPrimary)
            .padding(.horizontal, on ? 12 : 0)
            .frame(minWidth: 40).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Hardware.accent : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(t.rawValue) tool")
    }

    private var selectRow: some View {
        HStack(spacing: 6) {
            Button { model.selectMode = false; model.range = nil } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.dashed").font(.system(size: 14, weight: .semibold))
                    Text("Select").font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(Hardware.onAccent).padding(.horizontal, 12).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 5).fill(Hardware.accent))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Leave Select mode")
            Menu { selectionMenu } label: { menuLabel("Selection") }
            Menu { functionsMenu } label: { menuLabel("Functions") }
            let has = hasOperands
            key("scissors", lit: false) { session.audioCut(trackID) }.disabled(!has).opacity(has ? 1 : 0.4).accessibilityLabel("Cut")
            key("doc.on.doc", lit: false) { session.audioCopy(trackID) }.disabled(!has).opacity(has ? 1 : 0.4).accessibilityLabel("Copy")
            let canPaste = !model.clipboard.isEmpty
            key("doc.on.clipboard", lit: false) { session.audioPaste(trackID) }.disabled(!canPaste).opacity(canPaste ? 1 : 0.4).accessibilityLabel("Paste")
            key("trash", lit: false) { session.audioDelete(trackID) }.disabled(!has).opacity(has ? 1 : 0.4).accessibilityLabel("Delete")
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
    }

    private var hasOperands: Bool { model.range != nil || !session.audioTargets(trackID).isEmpty }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 14, weight: .medium))
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
        }
        .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 10).frame(height: 30)
    }

    @ViewBuilder private var selectionMenu: some View {
        Button("Select All") { session.audioSelectAll(trackID) }
        Button("Select All Following of Same Track") { session.audioSelectFollowingSameTrack(trackID) }
        Button("Select All Following") { session.audioSelectFollowing(trackID) }
        Button("Select All on Focused Track") { session.audioSelectAll(trackID) }
        Button("Select All Inside Cycle on Focused Track") { session.audioSelectInsideCycle(trackID) }
        Divider()
        Button("Deselect All") { session.audioDeselectAll() }
    }

    @ViewBuilder private var functionsMenu: some View {
        let targets = session.audioTargets(trackID)
        let none = targets.isEmpty
        Menu("Edit") {
            Button("Undo") { session.undo() }
            Button("Redo") { session.redo() }
            Divider()
            Button("Duplicate") { session.audioDuplicate(trackID) }.disabled(none)
            Menu("Repeat") {
                ForEach([1, 2, 3, 4, 8], id: \.self) { n in Button("\(n)×") { session.audioRepeat(trackID, times: n) } }
            }.disabled(none)
            Button(targets.allSatisfy(\.muted) && !none ? "Unmute" : "Mute") { session.audioSetMuted(trackID, !(targets.allSatisfy(\.muted))) }.disabled(none)
            Button(targets.allSatisfy(\.looped) && !none ? "Loop Off" : "Loop On") { session.audioSetLooped(trackID, !(targets.allSatisfy(\.looped))) }.disabled(none)
            Button("Join") { session.audioJoin(trackID) }.disabled(targets.count < 2)
            Button("Bounce in Place…") { if let r = targets.first { session.openBounceInPlace(regionID: r.id, trackID: trackID, regionIDs: targets.map(\.id)) } }.disabled(none)
            Divider()
            Button("Create MIDI Track from Flex Pitch Data") { session.createMIDITrackFromFlexPitch(trackID) }
        }
        Menu("Cycle") {
            Button("Set Cycle to Selection") { session.audioCycleToSelection(trackID) }.disabled(none && model.range == nil)
            Button(session.project.transport.loopEnabled ? "Cycle Off" : "Cycle On") { session.toggleLoop() }
            Button("Select All Inside Cycle") { session.audioSelectInsideCycle(trackID) }
        }
        takesMenu(targets)
        Menu("Name and Color") {
            Button("Rename…") { renameText = targets.first?.name ?? ""; showRename = true }.disabled(none)
            Button("Name Regions by Track Name") { session.audioNameByTrack(trackID) }.disabled(none)
            Menu("Color") {
                Button("Track Color") { session.audioSetColor(trackID, nil) }
                ForEach(TrackColor.allCases, id: \.self) { c in Button(c.rawValue.capitalized) { session.audioSetColor(trackID, c) } }
            }.disabled(none)
        }
        Menu("Stem Separation") {
            if let r = targets.first { StemSeparationMenuItems(regionID: r.id, trackID: trackID) }
        }.disabled(targets.count != 1)
        Button("Pitch Detection") { if let r = targets.first { session.runClipAction(.pitchDetect, regionID: r.id, trackID: trackID) } }.disabled(targets.count != 1)
        // Spectral Edit…: the clip as a picture of its frequencies; a box drawn on it is cut, turned
        // down or up, or kept alone (Editors/SpectralEditorView.swift). One clip at a time.
        Button("Spectral Edit…") { if let r = targets.first { session.openSpectralEditor(regionID: r.id, trackID: trackID) } }.disabled(targets.count != 1)
        Button("Extract Notes to MIDI") { if let r = targets.first { session.extractNotes(regionID: r.id, trackID: trackID) } }.disabled(targets.count != 1)
        Button("Extract Drums to MIDI") { if let r = targets.first { session.extractDrums(regionID: r.id, trackID: trackID) } }.disabled(targets.count != 1)
        Menu("Move") {
            Button("To Playhead") { session.audioMoveToPlayhead(trackID) }
            Button("Nudge Left \(snapText)") { session.audioNudge(trackID, beats: -nudgeBeats) }
            Button("Nudge Right \(snapText)") { session.audioNudge(trackID, beats: nudgeBeats) }
            Button("Nudge Left 1 Bar") { session.audioNudge(trackID, beats: -session.beatsPerBar) }
            Button("Nudge Right 1 Bar") { session.audioNudge(trackID, beats: session.beatsPerBar) }
        }.disabled(none)
        Menu("Trim") {
            Button("Start to Playhead") { session.audioTrimStartToPlayhead(trackID) }.disabled(none)
            Button("End to Playhead") { session.audioTrimEndToPlayhead(trackID) }.disabled(none)
            Button("Remove Overlaps") { session.audioRemoveOverlaps(trackID) }
        }
        Menu("Split") {
            Button("At Playhead") { session.audioSplitAtPlayhead(trackID) }
            Button("At Cycle Locators") { session.audioSplitAtLocators(trackID) }
            Button("At Selection Range") { session.audioSplitAtRange(trackID) }.disabled(model.range == nil)
        }
        Menu("Chords") {
            Button("Detect Chords (every 2 beats)") { session.audioDetectChords(trackID, windowBeats: 2) }.disabled(none)
            Button("Detect Chords (every beat)") { session.audioDetectChords(trackID, windowBeats: 1) }.disabled(none)
            Button("Detect Chords (every bar)") { session.audioDetectChords(trackID, windowBeats: session.beatsPerBar) }.disabled(none)
            Button("Create Chord Track (MIDI)") { session.audioCreateChordTrack(trackID) }.disabled(none)
            Button("Clear Chords") { session.audioClearChords(trackID) }.disabled(none || targets.allSatisfy { $0.chords.isEmpty })
            Divider()
            Button("Detect Key") { if let r = targets.first { session.runClipAction(.keyDetect, regionID: r.id, trackID: trackID) } }.disabled(none)
            Button("Detect Key and Match Project") { if let r = targets.first { session.runClipAction(.detectAndMatch, regionID: r.id, trackID: trackID) } }.disabled(none)
        }
        Button("Normalize Region Gain…") { showNormalize = true }.disabled(none)
        Menu("Tempo") {
            Button("Tempo Detect") { if let r = targets.first { session.runClipAction(.tempoDetect, regionID: r.id, trackID: trackID) } }
            Button("Match Track Tempo (\(Session.tempoText(session.project.tempo)))") { if let r = targets.first { session.runClipAction(.matchTrackTempo, regionID: r.id, trackID: trackID) } }
            Button("Track Match (Project Tempo to Audio)") { if let r = targets.first { session.runClipAction(.trackMatch, regionID: r.id, trackID: trackID) } }
        }.disabled(none)
    }

    /// Takes and Folders: pack, choose a take, step, delete, unpack, flatten (comp = split, then
    /// pick a take per piece).
    @ViewBuilder private func takesMenu(_ targets: [Region]) -> some View {
        let folder = targets.first(where: \.isTakeFolder)
        Menu("Takes and Folders") {
            Button("Pack Take Folder") { session.audioPackTakeFolder(trackID) }.disabled(targets.count < 2)
            if let f = folder {
                Section("Active Take") {
                    ForEach(Array(f.takes.enumerated()), id: \.element.id) { i, t in
                        Button { session.audioSelectTake(trackID, i) } label: {
                            if i == f.activeTake { MenuCheckedLabel(t.name) } else { Text(t.name) }
                        }
                    }
                }
            }
            Button("Next Take") { session.audioStepTake(trackID, by: 1) }.disabled(folder == nil)
            Button("Previous Take") { session.audioStepTake(trackID, by: -1) }.disabled(folder == nil)
            Divider()
            Button("Delete Active Take", role: .destructive) { session.audioDeleteActiveTake(trackID) }.disabled(folder == nil)
            Button("Unpack to New Tracks") { session.audioUnpackToTracks(trackID) }.disabled(folder == nil)
            Button("Flatten") { session.audioFlatten(trackID) }.disabled(folder == nil)
            Button("Flatten and Merge") { session.audioFlattenAndMerge(trackID) }.disabled(targets.count < 2)
        }
    }

    private var nudgeBeats: Double { model.snapBeats(beatsPerBar: session.beatsPerBar, main: session.arrangeSnap) }
    private var snapText: String { ZoomGrid.label(nudgeBeats, beatsPerBar: session.beatsPerBar) }
    /// The Snap chip: "Line 1/16", "1/2 step", "Main Beat".
    private var snapReadout: String {
        model.snap.chip(resolved: session.audioSnapValue, beatsPerBar: session.beatsPerBar,
                        lineBeats: model.lineBeats(beatsPerBar: session.beatsPerBar))
    }

    private var snapMenu: some View {
        Menu { SnapMenuItems(selection: $model.snap, includeMain: true, lineBeats: model.lineBeats(beatsPerBar: session.beatsPerBar), beatsPerBar: session.beatsPerBar) } label: {
            VStack(spacing: 1) {
                Text("Snap").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                HStack(spacing: 3) {
                    Text(snapReadout)
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                }
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            Button { model.zoom(by: 1.5, anchorX: ZoomKeyAnchor.x(scroll: model.scrollBeats, pointsPerBeat: model.pointsPerBeat, width: Double(laneWidth), playhead: session.playheadBeats)) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
            Button { model.zoom(by: 1 / 1.5, anchorX: ZoomKeyAnchor.x(scroll: model.scrollBeats, pointsPerBeat: model.pointsPerBeat, width: Double(laneWidth), playhead: session.playheadBeats)) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
            Button { zoomToFit() } label: { Label("Zoom to Fit Regions", systemImage: "arrow.left.and.right.square") }
            Divider()
            Button { model.waveZoom = min(model.waveZoom * 1.5, 32) } label: { Label("Waveform Zoom In", systemImage: "arrow.up.and.down") }
            Button { model.waveZoom = max(model.waveZoom / 1.5, 1) } label: { Label("Waveform Zoom Out", systemImage: "arrow.down.forward.and.arrow.up.backward") }
            Button("Reset Waveform Zoom") { model.waveZoom = 1 }
            Divider()
            DAWMenuChecklist(watching: model) {
                Toggle("Follow Playhead", isOn: $model.follow)
                Toggle("Amplitude in dBFS", isOn: $model.scaleInDecibels)
            }
            Divider()
            Button { showImporter = true } label: { Label("Import Audio File…", systemImage: "square.and.arrow.down") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 40, height: 30).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
        }
    }

    /// Pinch zoom: time around the point under the fingers / pointer (`p`, in the editor body's
    /// points, scale column included), or the waveform's height.
    private func zoom(_ scale: Double, horizontal: Bool, at p: CGPoint, laneWidth w: CGFloat) {
        if horizontal {
            model.zoom(by: scale, anchorX: Double(min(max(p.x - Self.scaleWidth, 0), w)))
        }
        else { model.waveZoom = min(max(model.waveZoom * scale, 1), 32) }
    }

    private func zoomToFit() {
        guard let t = session.project.track(trackID), let a = t.regions.map(\.startBeats).min(), let b = t.regions.map(\.endBeats).max(), b > a else { return }
        let span = (b - a) * 1.08
        model.pointsPerBeat = min(max(Double(laneWidth) / span, AudioEditorModel.minPointsPerBeat), AudioEditorModel.maxPointsPerBeat)
        model.scrollBeats = max(0, a - (b - a) * 0.04)
    }

    private func key(_ icon: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { ConsoleKeyCap(icon: icon, lit: lit, tint: Hardware.accent, width: 40, height: 30, iconSize: 14) }
            .buttonStyle(.plain)
    }

    // MARK: Body

    private func editorBody(_ track: Track) -> some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width - Self.scaleWidth)
            let autoH: CGFloat = model.showAutomation ? min(140, geo.size.height * 0.35) : 0
            let laneH = max(60, geo.size.height - Self.rulerHeight - autoH)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Rectangle().fill(Hardware.panel).frame(width: Self.scaleWidth, height: Self.rulerHeight)
                    AERuler(model: model, view: model.view, width: w).frame(width: w, height: Self.rulerHeight)
                }
                HStack(spacing: 0) {
                    AEScale(model: model, stereo: isStereo(track), height: laneH)
                        .frame(width: Self.scaleWidth, height: laneH)
                    AELane(track: track, model: model, view: model.view, width: w, height: laneH,
                           onRename: { r in renameText = r.name; showRename = true })
                        .frame(width: w, height: laneH)
                        .clipped().contentShape(Rectangle())
                }
                if model.showAutomation {
                    HStack(spacing: 0) {
                        Text("VOL").font(Hardware.label(9)).foregroundStyle(Hardware.textSecondary).frame(width: Self.scaleWidth, height: autoH).background(Hardware.panel)
                        AEAutomation(track: track, view: model.view, width: w)
                            .frame(width: w, height: autoH).clipped().contentShape(Rectangle())
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                AEPlayhead(model: model, view: model.view, height: geo.size.height)
                    .frame(width: w, height: geo.size.height)
                    .offset(x: Self.scaleWidth)
                    .allowsHitTesting(false)
            }
            .overlay(RollGestures(onPinch: { scale, horizontal, anchor in
                zoom(scale, horizontal: horizontal, at: anchor, laneWidth: w)
            }, onPan: { dx, _ in
                if abs(dx) > 2, session.engine.publishedTransport.playing { model.followPause.scrolled() }   // pauses Follow for a moment
                model.scrollBeats = max(0, model.scrollBeats - Double(dx) / model.pointsPerBeat)
            }, onTouchHold: { p in session.showTouchToolBubble(.audioEditor, at: p) },
               onTwoFingers: { on in model.twoFingers = on }, pinchOwner: pinchOwner,
               onOptionScroll: { session.optionScrolled() }, wheelScrollsSideways: true,
               onWheel: { ClipGainWheel.take($0, window: .audioEditor, session: session) }))
            // Trackpad / touchpad pinch (no fingers on the screen): spread to zoom in, pinch to
            // zoom out, around the pointer; ⇧ zooms time and the waveform together. The Tracks area's path.
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { value in
                        let last = trackpadScale ?? 1
                        trackpadScale = value
                        guard !model.twoFingers, pinchOwner.claim(.swiftUI) else { return }
                        let anchor = pointer.at ?? CGPoint(x: Self.scaleWidth + w / 2, y: geo.size.height / 2)
                        let step = Double(value / max(last, 0.0001))
                        zoom(step, horizontal: true, at: anchor, laneWidth: w)
                        if Trackpad.pinchAxes(shift: session.shiftHeld).vertical { zoom(step, horizontal: false, at: anchor, laneWidth: w) }
                    }
                    .onEnded { _ in trackpadScale = nil; pinchOwner.release(.swiftUI) })
            .onContinuousHover { pointer.follow($0) }
            // Where the pointer is (global): it takes the tool's shape here, and ⌥ opens the pie on it.
            .cursorEditorSurface(.audioEditor)
            .background(AEFollower(model: model, width: Double(w)))
            .onAppear { laneWidth = w }
            .onChange(of: geo.size.width) { _ in laneWidth = w }
        }
    }

    private func isStereo(_ track: Track) -> Bool {
        let ids = Set(track.regions.compactMap(\.audioClipID))
        let clips = session.project.audioClips.filter { ids.contains($0.id) }
        return clips.isEmpty || clips.contains { $0.channels > 1 }
    }
}

// MARK: - Ruler (bars, cycle range; tap or drag to move the playhead)

private struct AERuler: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: AudioEditorModel
    @ObservedObject var view: AEViewBox
    let width: CGFloat
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let tr = session.project.transport
        let bpb = session.beatsPerBar
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Hardware.panel))
            let ppb = model.pointsPerBeat
            // Cycle range: bright when on, faint when off.
            let cx0 = CGFloat((tr.loopStartBeats - model.scrollBeats) * ppb), cx1 = CGFloat((tr.loopEndBeats - model.scrollBeats) * ppb)
            if cx1 > 0, cx0 < size.width {
                let band = CGRect(x: cx0, y: 0, width: cx1 - cx0, height: size.height * 0.55)
                ctx.fill(Path(band), with: .color(Color(red: 0.80, green: 0.74, blue: 0.30).opacity(tr.loopEnabled ? 0.95 : 0.30)))
            }
            // Ticks at the editor's own snap, like its grid (Model/Snap.swift, SnapGrid).
            let line = SnapGrid.drawStep(session.audioSnapValue, pointsPerBeat: ppb, beatsPerBar: bpb)
            let labelEvery = Double(RulerBars.step(pointsPerBar: bpb * ppb))     // bars between numbers: 1, 2, 4, 8… (Tracks area's rule)
            let end = model.scrollBeats + Double(size.width) / ppb
            var i = Int((model.scrollBeats / line).rounded(.down))
            while Double(i) * line <= end {
                let b = Double(i) * line
                let x = CGFloat((b - model.scrollBeats) * ppb)
                let isBar = abs(b / bpb - (b / bpb).rounded()) < 1e-6
                let tick = isBar ? size.height : size.height * 0.3
                ctx.fill(Path(CGRect(x: x, y: size.height - tick, width: 1, height: tick)), with: .color(Color.white.opacity(isBar ? 0.45 : 0.2)))
                if isBar {
                    let bar = Int((b / bpb).rounded())
                    if Double(bar).truncatingRemainder(dividingBy: labelEvery) == 0 {
                        ctx.draw(Text("\(bar + 1)").font(.system(size: 11, weight: .medium)).foregroundColor(Hardware.textPrimary),
                                 at: CGPoint(x: x + 4, y: 8), anchor: .leading)
                    }
                }
                i += 1
            }
            ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(.black))
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            guard pressGate.admit(g.startLocation) else { return }
            session.locate(beats: model.scrollBeats + Double(g.location.x) / model.pointsPerBeat)
        })
        .accessibilityLabel("Ruler; tap to move the playhead")
    }
}

// MARK: - Amplitude scale

private struct AEScale: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: AudioEditorModel
    let stereo: Bool
    let height: CGFloat

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Hardware.panel))
            let wave = size.height - AudioEditorView.nameBand
            let channels = stereo ? 2 : 1
            let chH = wave / CGFloat(channels)
            for c in 0..<channels {
                let mid = AudioEditorView.nameBand + chH * (CGFloat(c) + 0.5)
                for f in [1.0, 0.5, 0.0, -0.5, -1.0] {
                    let y = mid - CGFloat(f) * (chH / 2 - 4)
                    ctx.fill(Path(CGRect(x: size.width - 6, y: y, width: 6, height: 1)), with: .color(Color.white.opacity(0.35)))
                    ctx.draw(Text(label(f)).font(.system(size: 10, design: .monospaced)).foregroundColor(Hardware.textSecondary),
                             at: CGPoint(x: size.width - 9, y: y), anchor: .trailing)
                }
            }
        }
    }

    private func label(_ f: Double) -> String {
        let a = f / model.waveZoom
        if model.scaleInDecibels {
            if abs(a) < 1e-9 { return "-∞" }
            return String(format: "%.0f", 20 * log10(abs(a)))
        }
        return "\(Int((a * 100).rounded()))"
    }
}

// MARK: - The lane: regions, waveforms, tools

private struct AELane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    @ObservedObject var model: AudioEditorModel
    @ObservedObject var view: AEViewBox
    let width: CGFloat
    let height: CGFloat
    /// Rename… in the region menu: the editor's name prompt.
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session

    private enum Mode { case none, move, trimLeft, trimRight, loop, split, stretch, copy, fadeIn, fadeOut, gain, range, erase }
    @State private var mode: Mode = .none
    @State private var originals: [Region] = []
    @State private var target: Region? = nil
    @State private var previewBeat: Double? = nil
    @State private var ghostDelta: Double = 0
    /// A Clip Gain drag: the regions it moves and each one's gain when it began.
    @State private var gainOrigins: [UUID: (track: UUID, decibels: Double)] = [:]
    /// A middle drag with the Pointer / Trim: Shift (or ⌥) decides move or copy, read again at
    /// every step and when the drag ends (Model/CopyDrag.swift). The Copy tool always copies.
    @State private var keyDecides = false
    @State private var lastDelta: Double? = nil
    /// The one-finger edit was taken back by a two-finger scroll / zoom; its end does nothing.
    @State private var takenBack = false
    /// Something (finger, Pencil, click) was down when this drag began; false = a trackpad scroll.
    @State private var pressedAtStart = true
    /// The selection when the one-finger touch began (put back on take-back).
    @State private var selectionAtStart: Set<UUID> = []
    @State private var regionAtStart: UUID? = nil
    @State private var rangeAtStart: ClosedRange<Double>? = nil

    /// The cursor and edit gestures share this momentary tool (Pointer when ⌘ is up).
    private var effectiveEditTool: EditTool { session.activeTool(.audioEditor) }
    private var effectiveAudioTool: AudioEditorTool { AudioEditorTool(effectiveEditTool) ?? .trim }
    private var effectiveSelectMode: Bool { effectiveEditTool == .marquee }

    private var ppb: Double { model.pointsPerBeat }
    private func beat(_ x: CGFloat) -> Double { model.scrollBeats + Double(x) / ppb }
    private func x(_ beat: Double) -> CGFloat { CGFloat((beat - model.scrollBeats) * ppb) }

    @Environment(\.gestureShieldLayer) private var shieldLayer
    /// This lane's name in the Intelligent Cursor's claims.
    @State private var cursorSource = "audioEditor." + UUID().uuidString

    /// Trackpad / mouse over the lane: the shape of what a press here does, by the same tests as
    /// `begin` (AudioEditorPointerRule, Model/CursorRules.swift).
    private func cursorHover(_ phase: HoverPhase) {
        // The region under the pointer: a mouse wheel there sets its gain with the Clip Gain tool.
        if case .active(let p) = phase, let r = region(at: p) {
            ClipGainWheel.hover(region: r.id, track: track.id, window: .audioEditor)
        } else {
            ClipGainWheel.leave(window: .audioEditor)
        }
        let engine = CursorEngine.shared
        guard !engine.quiet, case .active(let p) = phase, mode == .none else { engine.leaveImmediately(cursorSource); return }
        let view = self
        let resolve: () -> CursorKind = {
            let r = view.region(at: p)
            let edge = r.map { RegionEdge.hit(x: Double(p.x - view.x($0.startBeats)), width: $0.lengthBeats * view.ppb) }
            let left = r.map { p.x < view.x($0.startBeats + $0.lengthBeats / 2) } ?? false
            return AudioEditorPointerRule.cursor(selectMode: view.effectiveSelectMode, tool: view.effectiveAudioTool, edge: edge,
                                                 leftHalf: left, copyHeld: view.session.copyHeld, cmdHeld: view.session.cmdHeld)
        }
        engine.claim(cursorSource, CursorClaim(kind: resolve(), level: CursorLevel.surface, layer: shieldLayer), again: resolve, live: true)
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        ZStack(alignment: .topLeading) {
            AEGrid(model: model, view: model.view, beatsPerBar: session.beatsPerBar, mainSnap: session.arrangeSnap)
            let regions = (session.project.track(track.id) ?? track).sortedRegions
            ForEach(regions) { r in
                if x(r.endBeats) > -2 && x(r.startBeats) < width + 2 {
                    regionView(r)
                }
            }
            overlays
            gainSliders(regions)
            if track.regions.isEmpty { emptyHint }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .gesture(drag)
        // Trackpad / mouse: the pointer shows what a press here does (Intelligent Cursor).
        .cursorEditorTarget(.audioEditor) { cursorHover($0) }
        .onDisappear { CursorEngine.shared.leave(cursorSource) }
        // Shift going down or up mid-drag: ghosts or the regions themselves follow at once.
        .onReceive(session.copyKey.$held) { _ in
            guard keyDecides, let d = lastDelta else { return }
            followCopyKey()
            if mode == .move { session.audioMove(originals, trackID: track.id, by: d, commit: false) } else if mode == .copy { ghostDelta = d }
        }
        .onChange(of: model.twoFingers) { on in
            if on { takeBack(); return }
            // Every finger is up. A cancelled touch never sends its end: clear the take-back here
            // (after any end that is still on its way).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                if takenBack, !model.twoFingers { takenBack = false; reset() }
            }
        }
    }

    /// Two fingers came down: undo whatever the first finger started (a move, trim, loop, copy
    /// ghost, split or stretch preview, a range), with no undo step, and put the selection back,
    /// so a pinch or scroll that lands on a clip never moves or cuts it.
    private func takeBack() {
        if mode != .none {
            session.cancelLiveEdit()
            model.selection = selectionAtStart
            session.selectedRegionID = regionAtStart
            model.range = rangeAtStart
        }
        takenBack = true
        reset()
    }

    private func reset() { mode = .none; originals = []; target = nil; previewBeat = nil; ghostDelta = 0; keyDecides = false; lastDelta = nil; gainOrigins = [:] }

    /// One step of a Clip Gain drag (Shift: fine); the last is one undo step.
    private func setGain(_ g: DragGesture.Value, anchor: UUID, commit: Bool) {
        session.setClipGain(gainOrigins, delta: ClipGain.delta(dy: Double(g.translation.height), fine: session.shiftHeld), anchor: anchor, commit: commit)
    }

    /// A middle drag follows the copy key: down = a copy (the live move is taken back and ghosts
    /// show where the copies land), up = a move again.
    private func followCopyKey() {
        guard keyDecides, mode == .move || mode == .copy else { return }
        let want: Mode = session.copyHeld ? .copy : .move
        guard want != mode else { return }
        if mode == .move { session.cancelLiveEdit() }
        ghostDelta = 0
        mode = want
    }

    private func isSelected(_ r: Region) -> Bool {
        model.selection.contains(r.id) || (!effectiveSelectMode && model.selection.isEmpty && session.selectedRegionID == r.id)
    }

    private func regionView(_ r: Region) -> some View {
        let selected = isSelected(r)
        let x0 = max(x(r.startBeats), -4), x1 = min(x(r.endBeats), width + 4)
        return AERegionView(region: r, trackColor: track.color, selected: selected, progress: session.regionProgress(for: r),
                            visibleStart: beat(x0), visibleEnd: beat(x1), pointsPerBeat: ppb, waveZoom: model.waveZoom,
                            buffer: session.engine.playBuffer(for: r),
                            stereo: (session.project.audioClips.first { $0.id == r.audioClipID }?.channels ?? 2) > 1,
                            tempo: session.project.tempo, sampleRate: session.engine.sampleRate,
                            markers: session.sliceMarkerBeats(for: r))
            .frame(width: max(2, x1 - x0), height: height)
            // Right-click / two-finger tap on the region: the same audio clip menu as the Tracks
            // area (UI/TracksMenus.swift › RegionMenu, UI/AudioClipMenu.swift). Before the offset,
            // so the menu's area is where the region is drawn.
            .dawClipContextMenu { RegionMenu(track: track, region: r, onRename: onRename) }
            // Right-click / Control-click on a region that isn't selected selects it first.
            .onDAWContextMenuOpen { _ in if !model.selection.contains(r.id) { pick(r) } }
            .offset(x: x0)
    }

    /// With the Clip Gain tool picked (or held on ⌘) and the audio editor in focus, each selected
    /// audio region shows the same volume slider as the Tracks area, just left of its start (kept
    /// on screen). The Tracks area shows its own only while it has the focus (R TOOL FOCUS).
    @ViewBuilder private func gainSliders(_ regions: [Region]) -> some View {
        let tool = session.activeTool(.audioEditor)
        let focused = session.focusedToolWindow == .audioEditor || mode == .gain
        ForEach(regions) { r in
            if focused, ClipGainSlider.shown(tool: tool, isAudio: r.kind == .audio, selected: isSelected(r)),
               x(r.endBeats) > 0, x(r.startBeats) < width {
                ClipGainSliderView(track: track, region: r, clipHeight: min(height - AudioEditorView.nameBand, 180), window: .audioEditor)
                    .offset(x: max(x(r.startBeats) - CGFloat(ClipGainSlider.travel), 2), y: AudioEditorView.nameBand)
                    .transition(.opacity)
            }
        }
        .motion(.folder, open: focused && tool == .gain)
    }

    @ViewBuilder private var overlays: some View {
        // Time range (Select mode).
        if let r = model.range {
            Rectangle().fill(Hardware.wash(0.16))
                .overlay(Rectangle().strokeBorder(Hardware.textPrimary.opacity(0.8), lineWidth: 1))
                .frame(width: max(1, x(r.upperBound) - x(r.lowerBound)), height: height)
                .offset(x: x(r.lowerBound))
                .allowsHitTesting(false)
        }
        // Split: where the cut will land.
        if mode == .split, let b = previewBeat {
            ZStack(alignment: .top) {
                Rectangle().fill(Color.white).frame(width: 2, height: height)
                Image(systemName: "scissors").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .padding(3).background(Circle().fill(Color.black.opacity(0.7)))
            }
            .offset(x: x(b) - 1)
            .allowsHitTesting(false)
        }
        // Stretch: the new length, with the factor.
        if mode == .stretch, let t = target, let b = previewBeat, b > t.startBeats {
            let f = (b - t.startBeats) / max(t.lengthBeats, 1e-9)
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                Text(String(format: "×%.2f", f)).font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.black).padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.accent)).padding(4)
            }
            .frame(width: max(2, x(b) - x(t.startBeats)), height: height)
            .offset(x: x(t.startBeats))
            .allowsHitTesting(false)
        }
        // Copy: ghosts where the copies will land.
        if mode == .copy {
            ForEach(originals) { o in
                let s = session.audioSnap(o.startBeats + ghostDelta)
                RoundedRectangle(cornerRadius: 3).fill(Hardware.textPrimary.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.textPrimary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                    .frame(width: max(2, CGFloat(o.lengthBeats * ppb)), height: height)
                    .offset(x: x(s))
                    .allowsHitTesting(false)
            }
        }
    }

    private var emptyHint: some View {
        VStack(spacing: 8) {
            Text("NO AUDIO ON THIS TRACK YET").font(Hardware.label(12)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
            Text("Drag a file from the browser onto the track, record into it, or use … › Import Audio File.")
                .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
        }
        .frame(width: width, height: height)
        .allowsHitTesting(false)
    }

    private func region(at p: CGPoint) -> Region? {
        let b = beat(p.x)
        return track.sortedRegions.last { $0.startBeats <= b && $0.endBeats >= b }
    }

    /// The regions a drag carries: the selection when the touched region is in it.
    private func carried(_ r: Region) -> [Region] {
        if model.selection.contains(r.id) {
            return track.sortedRegions.filter { model.selection.contains($0.id) }
        }
        return [r]
    }

    private func pick(_ r: Region?) {
        session.select(track.id)
        session.selectedRegionID = r?.id
        if let r { model.selection = [r.id] } else { model.selection = [] }
        model.range = nil
    }

    // MARK: Gesture: one finger, the current tool

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                if takenBack { return }
                if model.twoFingers || PressDown.count >= 2 { takeBack(); return }
                // A trackpad / mouse two-finger scroll reaches this drag with nothing pressed: a
                // scroll, never an edit (PressDown, UI/ToolCursor.swift).
                if mode == .none {
                    pressedAtStart = PressDown.isDown
                    if !PressDown.dragIsEdit(pressed: pressedAtStart) { return }
                }
                let moved = abs(g.translation.width) > 4 || abs(g.translation.height) > 4
                if mode == .none {
                    guard moved || effectiveAudioTool == .split && !effectiveSelectMode else { return }
                    selectionAtStart = model.selection
                    regionAtStart = session.selectedRegionID
                    rangeAtStart = model.range
                    begin(g)
                }
                update(g)
            }
            .onEnded { g in
                if takenBack || model.twoFingers {
                    // The touch became a two-finger scroll / zoom: no tap, no locate, no edit.
                    takenBack = model.twoFingers
                    reset()
                    return
                }
                // A scroll's drag (nothing was pressed): no tap, no locate, no edit.
                if mode == .none && !pressedAtStart { reset(); return }
                let moved = abs(g.translation.width) > 4 || abs(g.translation.height) > 4
                if mode == .none || (mode == .split && !moved) {
                    tap(at: g.location)
                } else {
                    finish(g)
                }
                reset()
            }
    }

    private func begin(_ g: DragGesture.Value) {
        let hit = region(at: g.startLocation)
        target = hit
        if effectiveAudioTool == .eraser { mode = .erase; return }
        if effectiveSelectMode { mode = .range; return }
        // ⌘ held over a region's start or end: the edge trims, as the pointer shows, whatever the
        // ⌘ tool (AudioEditorPointerRule.keptEdge); the ⌘ tool takes the rest of the region.
        if let r = hit, let edge = AudioEditorPointerRule.keptEdge(cmdHeld: session.cmdHeld,
                                                                   edge: RegionEdge.hit(x: Double(g.startLocation.x - x(r.startBeats)), width: r.lengthBeats * ppb)) {
            mode = edge == .start ? .trimLeft : .trimRight; originals = [r]
            if !model.selection.contains(r.id) { pick(r) }
            return
        }
        switch effectiveAudioTool {
        case .eraser: mode = .erase
        case .split:
            mode = .split
        case .trim:
            guard let r = hit else { mode = .range; return }
            let local = Double(g.startLocation.x - x(r.startBeats))
            switch RegionEdge.hit(x: local, width: r.lengthBeats * ppb) {
            case .start: mode = .trimLeft; originals = [r]
            case .end: mode = .trimRight; originals = [r]
            case .middle:
                // Shift-drag (or ⌥-drag) copies, the originals staying put; Shift let go before
                // the drag ends makes it a move. The selection goes along when the region is in it.
                mode = session.copyHeld ? .copy : .move
                keyDecides = true
                originals = carried(r)
            }
            if !model.selection.contains(r.id) { pick(r) }
        case .loop:
            guard let r = hit else { mode = .range; return }
            mode = .loop; originals = [r]; pick(r)
        case .stretch:
            guard let r = hit else { mode = .range; return }
            mode = .stretch; originals = [r]; pick(r)
        case .copy:
            guard let r = hit else { mode = .range; return }
            mode = .copy; originals = carried(r)
            if !model.selection.contains(r.id) { pick(r) }
        case .fade:
            // Fade: drag in the region's left half sets its fade-in, the right half its fade-out.
            guard let r = hit else { mode = .range; return }
            mode = g.startLocation.x < x(r.startBeats + r.lengthBeats / 2) ? .fadeIn : .fadeOut
            originals = [r]; pick(r)
        case .gain:
            // Clip Gain: up / down raises / lowers the region's gain (every selected region
            // when it is among them), as the Tracks area's tool does (Model/ClipGain.swift).
            guard let r = hit else { mode = .range; return }
            if !model.selection.contains(r.id) { pick(r) }
            mode = .gain; originals = [r]
            gainOrigins = session.audioEditorGainOrigins(regionID: r.id, trackID: track.id)
        }
    }

    private func update(_ g: DragGesture.Value) {
        let b = beat(g.location.x)
        let d = Double(g.translation.width) / ppb
        if keyDecides { followCopyKey(); lastDelta = d }
        switch mode {
        case .move: session.audioMove(originals, trackID: track.id, by: d, commit: false)
        case .trimLeft: if let o = originals.first { session.audioTrim(o, trackID: track.id, leftTo: b, commit: false) }
        case .trimRight: if let o = originals.first { session.audioTrim(o, trackID: track.id, rightTo: b, commit: false) }
        case .loop: if let o = originals.first { session.audioLoop(o, trackID: track.id, rightTo: b, commit: false) }
        case .split, .stretch: previewBeat = session.audioSnap(b)
        case .copy: ghostDelta = d
        case .fadeIn: if let o = originals.first { session.setFade(o.id, trackID: track.id, fadeIn: session.audioSnap(b) - o.startBeats, commit: false) }
        case .fadeOut: if let o = originals.first { session.setFade(o.id, trackID: track.id, fadeOut: o.endBeats - session.audioSnap(b), commit: false) }
        case .gain: if let o = originals.first { setGain(g, anchor: o.id, commit: false) }
        case .range:
            let a = session.audioSnap(beat(g.startLocation.x)), e = session.audioSnap(b)
            model.range = a == e ? nil : min(a, e)...max(a, e)
        case .none, .erase: break
        }
    }

    private func finish(_ g: DragGesture.Value) {
        let b = beat(g.location.x)
        let d = Double(g.translation.width) / ppb
        followCopyKey()   // release order: Shift still down = a copy, let go of first = a move
        switch mode {
        case .move: session.audioMove(originals, trackID: track.id, by: d, commit: true)
        case .trimLeft: if let o = originals.first { session.audioTrim(o, trackID: track.id, leftTo: b, commit: true) }
        case .trimRight: if let o = originals.first { session.audioTrim(o, trackID: track.id, rightTo: b, commit: true) }
        case .loop: if let o = originals.first { session.audioLoop(o, trackID: track.id, rightTo: b, commit: true) }
        case .split: session.audioSplit(track.id, at: b)
        case .stretch: if let o = originals.first { session.audioStretch(o, trackID: track.id, toLength: session.audioSnap(b) - o.startBeats) }
        case .copy: session.audioCopyDrag(originals, trackID: track.id, by: d)
        case .fadeIn: if let o = originals.first { session.setFade(o.id, trackID: track.id, fadeIn: session.audioSnap(b) - o.startBeats, commit: true) }
        case .fadeOut: if let o = originals.first { session.setFade(o.id, trackID: track.id, fadeOut: o.endBeats - session.audioSnap(b), commit: true) }
        case .gain: if let o = originals.first { setGain(g, anchor: o.id, commit: true) }
        case .range:
            // Outside Select mode a range drawn on empty space selects the regions it touches.
            if !effectiveSelectMode, let r = model.range {
                model.selection = Set(track.regions.filter { $0.endBeats > r.lowerBound && $0.startBeats < r.upperBound }.map(\.id))
                model.range = nil
            }
        case .none, .erase: break
        }
    }

    private func tap(at p: CGPoint) {
        let hit = region(at: p)
        if effectiveAudioTool == .eraser {
            guard let r = hit else { return }
            session.deleteRegion(r.id, trackID: track.id)
            model.selection.remove(r.id)
            session.selectedRegionIDs.remove(r.id)
            return
        }
        if effectiveSelectMode {
            model.range = nil
            guard let r = hit else { model.selection = []; return }
            session.select(track.id)
            if model.selection.contains(r.id) { model.selection.remove(r.id) } else { model.selection.insert(r.id) }
            session.selectedRegionID = model.selection.contains(r.id) ? r.id : model.selection.first
            return
        }
        if effectiveAudioTool == .split, hit != nil {
            session.audioSplit(track.id, at: beat(p.x))
            return
        }
        // Shift-click adds the region to the selection or takes it out.
        if session.shiftHeld, let r = hit { toggle(r); return }
        pick(hit)
        if hit == nil { session.locate(beats: beat(p.x)) }
    }

    /// Shift-click: the region joins the selection, or leaves it if it was in.
    private func toggle(_ r: Region) {
        session.select(track.id)
        var sel = model.selection
        if sel.isEmpty, let cur = session.selectedRegionID, track.regions.contains(where: { $0.id == cur }) { sel = [cur] }
        if sel.contains(r.id) { sel.remove(r.id) } else { sel.insert(r.id) }
        model.selection = sel
        session.selectedRegionID = sel.contains(r.id) ? r.id : sel.first
        model.range = nil
    }
}

// MARK: - Grid behind the regions

private struct AEGrid: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: AudioEditorModel
    @ObservedObject var view: AEViewBox
    let beatsPerBar: Double
    /// The Tracks area's snap, which the editor's Main follows.
    let mainSnap: SnapValue

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Hardware.windowWell))
            let ppb = model.pointsPerBeat
            // Lines at the editor's own snap (Smart: the zoom's grid), each a whole multiple of
            // the step so triplet lines never drift (Model/Snap.swift, SnapGrid).
            let line = SnapGrid.drawStep(model.snap.resolved(main: mainSnap), pointsPerBeat: ppb, beatsPerBar: beatsPerBar)
            let end = model.scrollBeats + Double(size.width) / ppb
            var i = Int((model.scrollBeats / line).rounded(.down))
            while Double(i) * line <= end {
                let b = Double(i) * line
                let x = CGFloat((b - model.scrollBeats) * ppb)
                let isBar = abs(b / beatsPerBar - (b / beatsPerBar).rounded()) < 1e-6
                ctx.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(Color.white.opacity(isBar ? 0.13 : 0.05)))
                i += 1
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - One region: name band and waveform (left / right), as it plays

private struct AERegionView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.displayScale) private var displayScale
    let region: Region
    let trackColor: TrackColor
    let selected: Bool
    /// A region-menu job running on it: drawn as the bar along its bottom.
    let progress: RegionProgress?
    let visibleStart: Double
    let visibleEnd: Double
    let pointsPerBeat: Double
    let waveZoom: Double
    let buffer: ClipBuffer?
    let stereo: Bool
    let tempo: Double
    let sampleRate: Double
    /// Slice markers (song beats); warped ones are pinned to the grid (Model/FlexTimeEdits.swift).
    var markers: [(beat: Double, warped: Bool)] = []

    private var tint: Color { (region.color ?? trackColor).color }

    var body: some View {
        let band = AudioEditorView.nameBand
        ZStack(alignment: .topLeading) {
            Rectangle().fill(tint.darker(0.55).opacity(region.muted ? 0.35 : 0.85))
                .crayonGrain(Rectangle(), active: paletteWatch.crayon && !paletteWatch.strongEdges)
            Rectangle().fill(tint.lighter(0.25).opacity(selected ? 0.95 : 0.7)).frame(height: band)
            HStack(spacing: 6) {
                Text(region.name + (region.looped ? " ⟳" : "")).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.black.opacity(0.8)).lineLimit(1)
                if abs(region.gainDecibels) > 0.05 {
                    Text(String(format: "%+.1f dB", region.gainDecibels)).font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.black.opacity(0.7))
                }
                if region.isTakeFolder {
                    Text("⧉ \(region.activeTake + 1)/\(region.takes.count)").font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.black.opacity(0.75))
                }
                if region.followsTempo {
                    Text("FOLLOW \(Session.tempoText(region.sourceTempo)) \(region.stretchMode.short)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(Color.black.opacity(0.75))
                        .lineLimit(1)
                }
                if region.muted { Image(systemName: "speaker.slash.fill").font(.system(size: 9)).foregroundStyle(Color.black.opacity(0.7)) }
            }
            .padding(.horizontal, 6).frame(height: band)
            SpectralWaveHost(buffer: buffer, sampleRate: sampleRate, mode: paletteWatch.crayon ? .colorMap : .classic) { mode, spectrum in
                ZStack {
                    MetalDrawing { size in waveDrawing(size: size, mode: mode, spectrum: spectrum) }
                    // Detected chords' names over the wave (text stays with SwiftUI).
                    if !region.chords.isEmpty {
                        Canvas { ctx, size in drawChords(&ctx, size: size) }
                    }
                }
            }
                .padding(.top, band)
            if let progress {
                GeometryReader { g in
                    ClipProgressBar(progress: progress, width: g.size.width)
                        .padding(.horizontal, 3).padding(.bottom, 3)
                        .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
                }
            }
        }
        .overlay(Rectangle().strokeBorder(selected ? Hardware.textPrimary : tint.opacity(0.8), lineWidth: selected ? 2 : 1))
        .allowsHitTesting(false)
    }

    /// The centre lines, slice markers and waveform (drawn by the GPU, Graphics/MetalCanvas.swift).
    private func waveDrawing(size: CGSize, mode: ClipSpectralMode, spectrum: ClipSpectralData?) -> DrawList<Color> {
        var list = DrawList<Color>()
        guard let buffer, buffer.frames > 0, size.width > 0 else { return list }
        let fpb = sampleRate * 60 / max(tempo, 1)
        let channels = stereo ? 2 : 1
        let chH = size.height / CGFloat(channels)
        let gain = Gain.linear(fromDecibels: region.gainDecibels)
        let color = tint.lighter(0.55)
        let px = 1 / max(displayScale, 1)
        for c in 0..<channels {
            let mid = chH * (CGFloat(c) + 0.5)
            list.fill(CGRect(x: 0, y: mid - px / 2, width: size.width, height: px), Color.white.opacity(0.18))
        }
        // Slice markers: thin lines, amber where Quantize Slices pinned the hit to the grid.
        var plain = DrawLayer(Color.white.opacity(0.45)), pinned = DrawLayer(Hardware.amber.opacity(0.9))
        for m in markers {
            let x = CGFloat((m.beat - visibleStart) * pointsPerBeat)
            guard x >= 0, x <= size.width else { continue }
            let line = CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)
            if m.warped { pinned.rects.append(line) } else { plain.rects.append(line) }
        }
        list.add(plain)
        list.add(pinned)
        // The region's own coordinates: x = 0 here is `from` points into the region.
        let segments = WaveLayout.region(width: Double(size.width), from: (visibleStart - region.startBeats) * pointsPerBeat,
                                         fullWidth: region.lengthBeats * pointsPerBeat, offsetBeats: region.offsetBeats,
                                         lengthBeats: region.lengthBeats, looped: region.looped,
                                         contentFrames: buffer.frames, framesPerBeat: fpb,
                                         loopLengthBeats: region.audioLoopPeriod, loopAnchorBeats: region.audioLoopAnchor)
        let lanes = (0..<channels).map { c in
            WaveLane(channel: stereo ? c : -1, mid: chH * (CGFloat(c) + 0.5), half: chH / 2 - 4)
        }
        // Region gain, fades and the waveform zoom scale the height, like the engine plays it.
        WaveformPainter.add(to: &list, buffer: buffer, segments: segments, lanes: lanes, scale: displayScale, color: color, level: Float(gain), mode: mode, spectrum: spectrum, crayon: paletteWatch.crayon) { x in
            let inRegion = visibleStart + Double(x) / pointsPerBeat - region.startBeats
            return CGFloat(waveZoom * gain * fade(inRegion))
        }
        return list
    }

    /// Detected chords: a label where each chord starts (once per pass of a looped region).
    private func drawChords(_ ctx: inout GraphicsContext, size: CGSize) {
        guard !region.chords.isEmpty else { return }
        for c in region.chords {
            let songBeat = region.startBeats + c.startBeats - region.offsetBeats
            guard songBeat + c.lengthBeats > region.startBeats, songBeat < region.endBeats else { continue }
            let x0 = CGFloat((max(songBeat, region.startBeats) - visibleStart) * pointsPerBeat)
            let x1 = CGFloat((min(songBeat + c.lengthBeats, region.endBeats) - visibleStart) * pointsPerBeat)
            guard x1 > 0, x0 < size.width else { continue }
            let rect = CGRect(x: x0 + 1, y: 2, width: max(2, x1 - x0 - 2), height: 16)
            ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(Color.black.opacity(0.55)))
            // A short chord's name stays in its box instead of running over the next chord's.
            var inside = ctx
            inside.clip(to: Path(roundedRect: rect, cornerRadius: 3))
            inside.draw(Text(c.name).font(.system(size: 11, weight: .bold)).foregroundColor(Hardware.amber),
                        at: CGPoint(x: rect.minX + 4, y: rect.midY), anchor: .leading)
        }
    }

    /// The fade gain at `b` beats into the region (equal-power, like the engine).
    private func fade(_ b: Double) -> Double {
        var g = 1.0
        if region.fadeInBeats > 0, b < region.fadeInBeats { g *= sin(max(0, b / region.fadeInBeats) * .pi / 2) }
        let toEnd = region.lengthBeats - b
        if region.fadeOutBeats > 0, toEnd < region.fadeOutBeats { g *= sin(max(0, toEnd / region.fadeOutBeats) * .pi / 2) }
        return g
    }
}

// MARK: - Automation under the waveform

/// The track's volume automation, scrolled and zoomed with the editor (watches only the view box).
private struct AEAutomation: View {
    let track: Track
    @ObservedObject var view: AEViewBox
    let width: CGFloat

    var body: some View {
        AutomationLaneView(track: track, width: width, startBeat: view.scrollBeats, pointsPerBeat: view.pointsPerBeat, edge: edge)
    }

    /// The lane is the editor's visible width; its drag-select scrolls the editor (never before beat 0).
    private var edge: AutomationLaneScroll {
        let view = self.view, w = Double(width)
        return AutomationLaneScroll(visibleBeat: { view.scrollBeats }, visibleWidth: { w },
                                    scroll: { dx in view.scrollBeats = max(0, view.scrollBeats + dx / max(view.pointsPerBeat, 1e-9)) })
    }
}

// MARK: - Playhead and follow

private struct AEPlayhead: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: AudioEditorModel
    @ObservedObject var view: AEViewBox
    let height: CGFloat
    @EnvironmentObject var clock: DisplayClock

    // The line and its head are a Core Animation layer that the song position moves
    // (UI/LayerPlayhead.swift); this view updates only on a scroll, a zoom or a palette change.
    var body: some View {
        LayerPlayhead(position: clock.position, scrollBeats: model.scrollBeats, pointsPerBeat: model.pointsPerBeat,
                      lineWidth: 1, color: Hardware.wash(0.9),
                      head: (color: Hardware.ink.opacity(0.9), top: AudioEditorView.rulerHeight - 10))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)
    }
}

private struct AEFollower: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var model: AudioEditorModel
    /// The lane's width (points): the beats on screen are worked out at each use, so a zoom
    /// never needs the editor to redraw this.
    let width: Double
    @EnvironmentObject var clock: DisplayClock
    @State private var catcher = PlayheadCatch()
    private var visibleBeats: Double { width / model.pointsPerBeat }

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onReceive(clock.playheadPosition.$value) { t in
                if let to = catcher.scroll(for: t, on: model.follow, paused: !model.followPause.following(),
                                           scroll: model.scrollBeats, visible: visibleBeats) {
                    model.scrollBeats = to
                }
            }
            .onChange(of: model.follow) { on in
                guard on, let to = Session.followScroll(scroll: model.scrollBeats, visible: visibleBeats,
                                                        playhead: clock.transport.positionBeats) else { return }
                model.scrollBeats = to
            }
    }
}
