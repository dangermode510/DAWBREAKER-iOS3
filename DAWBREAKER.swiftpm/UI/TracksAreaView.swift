// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - The Tracks Area
//
// Where each track's audio and MIDI live as Regions on a timeline. Track headers on the left,
// the bar ruler across the top, lanes with regions, the playhead and the cycle range. The
// local toolbar above the lanes is the tool matrix: POINTER (move, trim by the lower corner
// handles), LOOP (drag the upper-right handle to repeat the content), SPLIT (tap or swipe
// down on a region to cut it there), TEXT (rename), STRETCH (audio time-stretch via Follow Tempo; MIDI stretches notes).
//
// Gestures: one finger acts on a region with the current tool; two fingers scroll the area
// without moving anything; pinch horizontally to zoom the grid, vertically to change lane
// height (trackpad pinch works the same way).

struct TracksAreaView: View {
    // Draw beneath the reserved panes without altering the visible editing viewport.
    var coveredLeading: CGFloat = 0
    var coveredBottom: CGFloat = 0
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// The header a Library drag is over: that one cell lights (HeaderCellDrop).
    @State private var headerDropTarget: UUID? = nil
    /// The trackpad pinch's last scale, so each change applies only its own step.
    @State private var trackpadScale: CGFloat? = nil
    @GestureState private var emptyRangeDragLive = false
    /// The lanes' width, for the zoom keys (they zoom around the playhead or the middle).
    @State private var renameTarget: (region: UUID, track: UUID, name: String)? = nil
    @State private var renameText = ""
    @State private var showRename = false
    @State private var trackRenameText = ""
    @State private var patchNameText = ""
    @State private var defaultPatchNameText = ""
    @State private var placementText = ""

    /// The ruler column grows by Label Punch's own punch ruler while it is on (UI/PunchRuler.swift);
    /// in the focus strip (Model/TrackFocus.swift › TracksAreaFit) it is the slim bar ruler alone.
    private func rulerHeight(_ fit: TracksAreaFit) -> CGFloat {
        fit.strip ? CGFloat(TracksAreaFit.stripRuler) : RulerView.height(punch: session.project.transport.punchEnabled)
    }

    /// Function buttons and ruler as they show with room to spare.
    static func barsHeight(punch: Bool) -> CGFloat {
        altToolbarHeight + RulerView.height(punch: punch)
    }

    // The toolbar watches the session only. The headers and lanes below it watch the scroll in
    // whole pages (Model/Timeline.swift › ArrangePage) and the drag box (Model/GestureBox.swift):
    // a scroll step moves them as one piece (ArrangeShift) and redraws only the ruler, the grid
    // and the playhead; they are rebuilt only when the scroll crosses into another page.
    //
    // The fit for the area's height (TracksAreaFit) applies equally to every row, and with less
    // room turns the area into the focus strip (no function buttons, slim ruler, one row).
    // Selecting a visible track does not change the row geometry or the viewport.
    var body: some View {
        let _ = session.structureVersion
        let _ = LagFinder.hit(.tracksArea)
        GeometryReader { geo in
            let area = Double(geo.size.height)
            let fit = session.tracksFit(area: area)
            VStack(spacing: 0) {
                if !fit.strip {
                    altToolbar
                        .tourSpot(.functionButtons)
                        .transition(.folderDrop)
                }
                ArrangePageReader(page: session.arrangeScroll.page) { page in
                    // `page` goes into the closures as a value: a closure that only reads the box
                    // captures nothing that changes on a zoom step, so SwiftUI kept the old lanes
                    // (clips drawn at the old zoom, shifted by the new scroll) until some other
                    // change redrew them (Model/Timeline.swift › ArrangePage).
                    // Nothing in the rows animates (zoom, scroll and edits land at once), except
                    // a track stack opening or closing (Motion.stackFold, UI/StackFoldViews.swift).
                    Watching(session.gesture) { pagedArea(fit, page: page).transaction { t in
                        if !Motion.isStackFold(t) { t.animation = nil; t.disablesAnimations = true }
                    } }
                }
            }
            .motion(.dock, value: fit)
            // Keep the focus in view on a real viewport change. A plain header tap is a selection,
            // not navigation; search, Select Track and arrow/focus steps call revealTrack explicitly.
            .onAppear { layOut(area: area, fit: fit) }
            .onChange(of: area) { layOut(area: $0, fit: session.tracksFit(area: $0)) }
            .onChange(of: fit) { layOut(area: area, fit: $0) }
            .onChange(of: rulerHeight(fit)) { _ in layOut(area: area, fit: fit) }
            .onChange(of: session.showMasterTrack) { _ in
                // Hiding Stereo Out must not leave the scroll beyond the remaining rows.
                session.scrollY = session.trackRows.clamped(session.scrollY)
                if session.selectedChannelID == session.project.master.id { keepFocusInView() }
            }
        }
        .background(Hardware.workspace)
        .alert("Track name", isPresented: Binding(get: { session.renameTrackRequest != nil }, set: { if !$0 { session.renameTrackRequest = nil } })) {
            TextField("Name", text: $trackRenameText)
            // Several tracks selected: they all take the name, numbered (NAME 1, NAME 2 …).
            Button("Rename") { if let id = session.renameTrackRequest { session.renameTracks(session.menuTracks(for: id), trackRenameText) }; session.renameTrackRequest = nil }
            Button("Cancel", role: .cancel) { session.renameTrackRequest = nil }
        }
        .onChange(of: session.renameTrackRequest) { id in trackRenameText = id.flatMap { session.project.track($0)?.name } ?? "" }
        .alert("Save patch", isPresented: Binding(get: { session.savePatchTracksRequest != nil }, set: { if !$0 { session.savePatchTracksRequest = nil } }),
               presenting: session.savePatchTracksRequest) { ids in
            TextField("Patch name", text: $patchNameText)
            Button("Save") { session.saveTrackPatches(ids, name: patchNameText); session.savePatchTracksRequest = nil }
            Button("Cancel", role: .cancel) { session.savePatchTracksRequest = nil }
        } message: { ids in
            Text(savePatchMessage(ids))
        }
        .onChange(of: session.savePatchTracksRequest) { ids in patchNameText = ids?.first.flatMap { session.project.track($0)?.name } ?? "" }
        .alert("Save as Default", isPresented: Binding(get: { session.saveAudioDefaultTrackRequest != nil },
                                                        set: { if !$0 { session.saveAudioDefaultTrackRequest = nil } }),
               presenting: session.saveAudioDefaultTrackRequest) { id in
            TextField("Patch name", text: $defaultPatchNameText)
            Button("Save") { session.saveAudioPatchAsDefault(id, name: defaultPatchNameText); session.saveAudioDefaultTrackRequest = nil }
            Button("Cancel", role: .cancel) { session.saveAudioDefaultTrackRequest = nil }
        } message: { _ in
            Text("Save this audio track's effects, console, input and monitoring as the default for new audio tracks.")
        }
        .onChange(of: session.saveAudioDefaultTrackRequest) { id in
            defaultPatchNameText = id.flatMap { session.project.track($0)?.name } ?? ""
        }
        .alert(session.clipPlacementRequest?.field.rawValue ?? "Clip Position",
               isPresented: Binding(get: { session.clipPlacementRequest != nil },
                                    set: { if !$0 { session.clipPlacementRequest = nil } }),
               presenting: session.clipPlacementRequest) { request in
            TextField("Beats or sample frames", text: $placementText)
            Button("Apply") { session.placeClip(request, text: placementText) }
                .disabled(session.placementBeat(request, text: placementText) == nil)
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text(request.field == .spot ? "Beats from song start, or sample frames such as 48000f."
                                        : "Source offset in beats, or project-rate frames such as 48000f. The clip stays in place.")
        }
        .onChange(of: session.clipPlacementRequest) { request in
            guard let request, let r = session.project.track(request.track)?.region(request.region) else { return }
            placementText = String(request.suggested ?? (request.field == .spot ? r.startBeats : r.offsetBeats))
        }
        .alert("Region name", isPresented: $showRename) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let t = renameTarget { session.renameRegion(t.region, trackID: t.track, renameText) } }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { clock.wake() }
    }

    /// The Tracks area laid out at `area` points with `fit`: the rows' part's height is stored
    /// (Model/LiveBoxes.swift › ArrangeScroll) and the focused track scrolled into view.
    private func layOut(area: Double, fit: TracksAreaFit) {
        let box = session.arrangeScroll
        let rowsHeight = max(0, area - Double(fit.strip ? 0 : Self.altToolbarHeight) - Double(rulerHeight(fit)))
        // SwiftUI may run more than one geometry callback for the same layout. Never reveal a
        // selected row on a same-size callback or a view remount: preserve the current scroll.
        guard box.areaHeight != area || box.rowsViewHeight != rowsHeight else { return }
        box.areaHeight = area
        box.rowsViewHeight = rowsHeight
        // Showing or hiding a track's pop-ups as clips are picked can resize the area.
        // A multi-pick is not a request to reveal its new focus. Only clamp if the new
        // legal scroll bounds require it; explicit navigation still calls revealTrack.
        if box.preservesSelectionViewport || session.laneSelect != nil || session.selectedRegionIDs.count > 1 {
            session.scrollY = session.trackRows.clamped(session.scrollY)
        } else {
            keepFocusInView()
        }
    }

    /// Glides the rows so the focused track is in view, when it is not.
    private func keepFocusInView() {
        guard let y = session.focusedTrackScroll() else { return }
        Motion.run(.dock) { session.scrollY = y }
    }

    @ViewBuilder private func pagedArea(_ fit: TracksAreaFit, page: ArrangePage) -> some View {
        let _ = session.structureVersion
        GeometryReader { geo in
                let headerWidth = CGFloat(session.headerWidth)
                HStack(spacing: 0) {
                    headers(fit, page: page)
                        .frame(width: headerWidth)
                        .tourSpot(.trackHeaders)
                        // Two fingers up / down over the track headers (glass or trackpad): while
                        // the open windows have shrunk the rows each touch moves the focus one track
                        // (a new touch for the next), the next track's row comes into view and its windows replace the
                        // last one's (Model/TrackFocus.swift › HeaderFocusScroll); at full height
                        // they scroll the rows like the lanes (TracksAreaFit.headersStepFocus).
                        // A pinch sets the track height; one-finger taps and drags on the headers
                        // are untouched.
                        .overlay(TracksGestures(
                            pan: { _, dy in
                                if dy != 0 { session.arrangeScroll.handMoved() }   // no clip drag starts mid-scroll
                                scrollTracks(dy: dy, areaHeight: geo.size.height, fit: fit)
                            },
                            // A pinch over the track headers (any direction, fingers or trackpad)
                            // resizes every track evenly; over the lanes it zooms time.
                            pinch: { scale, _, _ in
                                if scale != 1 { session.scaleLaneHeights(by: Double(scale)) }
                            },
                            touchPinch: { on in
                                session.touchPinchActive = on
                                if on { RubberBandDrag.interrupt(session) }
                            },
                            touchScroll: { on in
                                session.touchScrollActive = on
                                if on { RubberBandDrag.interrupt(session) }
                            },
                            optionScroll: { session.optionScrolled() },
                            stepsFocus: fit.headersStepFocus,
                            focusStep: { n in session.stepTrack(by: n) }))
                        .zIndex(1)
                    HeaderWidthToggle().zIndex(1)
                    lanes(size: CGSize(width: max(0, geo.size.width - headerWidth - 8), height: geo.size.height),
                          fit: fit, page: page,
                          backdropLeading: ArrangementBackdropGeometry.leading(side: coveredLeading, header: headerWidth + 8),
                          backdropBottom: coveredBottom)
                }
            }
    }

    /// The function buttons row.
    static let altToolbarHeight: CGFloat = 60

    // MARK: Function buttons (UI/ShellTheme.swift)

    /// No window title (the keys take that room): header size, regions, automation · Select · Pointer, Pencil, Paint, Trim, Loop, Scissors, Stretch,
    /// Snap · Follow · zoom · Snap to Scale and key/scale menu. No duplicate Files, White or Reject keys. When the window is too narrow the row scrolls sideways.
    private var altToolbar: some View {
        // Keep one stable, leading-anchored scroll container as groups fold.
        // The row retains its intrinsic width; no centred ViewThatFits candidate.
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                altToolbarRow(compact: true).stillWhileKnobsTurn()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            masterPitchKey.padding(.trailing, 10)
        }
        .frame(height: Self.altToolbarHeight)
        // Spatial: the same thin frost as the Library and the Fader window (GlassBand; the
        // arrangement chrome elsewhere).
        .background { if paletteWatch.spatial && !paletteWatch.solidGlass { GlassBand() } else { Hardware.arrangementChrome } }
    }

    /// Master Pitch is a project setting, not a clip/track edit or a final-bus effect.
    /// Keep one directly accessible button at the toolbar's right edge even in a narrow window.
    private var masterPitchKey: some View {
        let _ = session.structureVersion
        let value = session.project.masterPitchSemitones
        let failed = session.engine.masterPitchFailed
        let preparing = session.engine.masterPitchPreparing
        let status = failed ? "RENDER FAILED" : preparing ? "PREPARING" : "\(TrackPlayback.signed(value)) ST"
        return Menu {
            Section("Master Pitch · Semitones") {
                ForEach(Array(MasterPitchRules.range.reversed()), id: \.self) { amount in
                    Button { session.setMasterPitch(amount) } label: {
                        let title = amount == 0 ? "0 · Original Pitch" : "\(TrackPlayback.signed(amount)) semitones"
                        if amount == value { MenuCheckedLabel(title) } else { Text(title) }
                    }
                }
            }
            Text("Drums and No Transpose tracks keep their pitch. Tempo stays fixed.")
        } label: {
            AltKeyFace(lit: value != 0, width: 106, height: 40) {
                VStack(spacing: 3) {
                    Text("Master Pitch").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(status).font(.system(size: 10, weight: .medium)).monospacedDigit().lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                }
            }
        }
        .disabled(session.renderJob != nil || session.takeInProgress)
        .accessibilityLabel("Master Pitch")
        .accessibilityValue("\(TrackPlayback.signed(value)) semitones\(preparing ? ", preparing audio" : failed ? ", render failed" : "")")
        .accessibilityHint("Changes project pitch without affecting tempo or drums")
    }

    /// The sections in their kept order: hold a header and drag it sideways to move its section
    /// (UI/EditorToolbarSection.swift).
    private func altToolbarRow(compact: Bool) -> some View {
        ToolbarSectionStrip(.tracks, spacing: compact ? 6 : 10) { id in
            altToolbarSection(id, compact: compact)
        }
        .padding(.horizontal, compact ? 10 : 14)
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: Self.altToolbarHeight)
    }

    @ViewBuilder private func altToolbarSection(_ id: String, compact: Bool) -> some View {
        let k: CGFloat = compact ? 54 : 62
        switch id {
        case "View":
            EditorToolbarSection("View") {
                HStack(spacing: 4) {
                    AltIconKey(icon: "list.bullet", lit: session.headerWidth >= 300, width: k, height: 40, labelUnderIcon: true, name: "Wide track headers") {
                        Motion.run(.panel) { session.toggleHeaderWidth() }
                    }
                    AltIconKey(icon: "rectangle", lit: !session.automationView, width: k, height: 40, labelUnderIcon: true, name: "Regions") { session.automationView = false }
                    AltIconKey(icon: "point.topleft.down.to.point.bottomright.curvepath", lit: session.automationView, width: k, height: 40, labelUnderIcon: true, name: "Automation") { session.automationView.toggle() }
                }
            }
        case "Tools":
            EditorToolbarSection("Tools") {
                HStack(spacing: 4) {
                    AltIconKey(icon: Self.selectKeyIcon, lit: session.trackSelectMode, width: k, height: 40, labelUnderIcon: true, name: "Select") { session.toggleTrackSelectMode() }
                    AltIconKey(icon: "cursorarrow", lit: session.tracksTool == .pointer && session.trackTool == .pointer, width: k, height: 40, labelUnderIcon: true, name: "Pointer") {
                        session.trackTool = .pointer; session.setTool(.pointer, window: .tracks)
                    }
                    // Pencil, Clip Gain and Scissors are the ⌘ tool (held ⌘ only): a click is always
                    // the Pointer with the Intelligent Cursor (R TOOLS, Session.setCmdTool).
                    AltIconKey(icon: "pencil", lit: session.tracksCmdTool == .pencil, width: k, height: 40, labelUnderIcon: true, name: "Pencil") { session.setCmdTool(.pencil, window: .tracks) }
                    AltIconKey(icon: EditTool.gain.symbol, lit: session.activeTool(.tracks) == .gain, width: k, height: 40, labelUnderIcon: true, name: "Clip Gain") { session.toggleClipGainTool(in: .tracks) }
                    AltIconKey(icon: "arrow.left.and.right.square", lit: session.trackTool == .pointer && session.tracksTool == .pointer, width: k, height: 40, labelUnderIcon: true, name: "Trim") { session.trackTool = .pointer }
                    AltIconKey(icon: "arrow.triangle.2.circlepath", lit: session.trackTool == .loop, width: k, height: 40, labelUnderIcon: true, name: "Loop") { session.trackTool = .loop }
                    AltIconKey(icon: "scissors", lit: session.tracksCmdTool == .scissors, width: k, height: 40, labelUnderIcon: true, name: "Scissors") { session.setCmdTool(.scissors, window: .tracks) }
                    AltIconKey(icon: EditTool.eraser.symbol, lit: session.tracksCmdTool == .eraser, width: k, height: 40, labelUnderIcon: true, name: "Eraser") { session.setCmdTool(.eraser, window: .tracks) }
                    AltIconKey(icon: "arrow.left.and.right", lit: session.trackTool == .stretch, width: k, height: 40, labelUnderIcon: true, name: "Stretch") {
                        session.trackTool = session.trackTool == .stretch ? .pointer : .stretch
                    }
                }
            }
        case "Snap":
            EditorToolbarSection("Snap") {
                // The arrangement zoom lives in ArrangeScroll, not in Session:
                // watching it HERE updates only the snap chip/menu as the grid
                // changes. Fixed step/beat/bar choices remain deliberately fixed.
                Watching(session.arrangeScroll) {
                    Menu {
                        SnapMenuItems(selection: $session.arrangeSnap, includeMain: false,
                                      lineBeats: session.arrangementLineBeats, beatsPerBar: session.beatsPerBar)
                        Section("Drag") {
                            ForEach(DragEditMode.allCases) { mode in
                                Button { session.dragEditMode = mode } label: {
                                    if session.dragEditMode == mode { MenuCheckedLabel(mode.rawValue) } else { Text(mode.rawValue) }
                                }
                            }
                        }
                        Section("Audio Edits") {
                            ZeroCrossingMenuItem()
                        }
                    } label: {
                        AltDropdownFace(text: snapLabel, width: compact ? 112 : 150)
                    }
                    .accessibilityLabel("Snap to grid")
                    .accessibilityValue(snapLabel)
                }
            }
        case "Navigate":
            EditorToolbarSection("Navigate") {
                HStack(spacing: 4) {
                    AltIconKey(icon: "arrow.right.to.line", lit: session.followArrange, width: k, height: 40, labelUnderIcon: true, name: "Follow playhead") { session.followArrange.toggle() }
                    AltIconKey(icon: "minus.magnifyingglass", width: k, height: 40, labelUnderIcon: true, name: "Zoom out") { zoom(by: 1 / 1.25) }
                    AltIconKey(icon: "plus.magnifyingglass", width: k, height: 40, labelUnderIcon: true, name: "Zoom in") { zoom(by: 1.25) }
                }
            }
        case "Scale":
            EditorToolbarSection("Scale") {
                ScaleSnapControls(compact: compact)
            }
        default:
            EmptyView()
        }
    }

    private var snapLabel: String {
        // Line and Cell follow both pinch and zoom-key changes ("Line 1/16", "Cell Bar");
        // a fixed resolution (Step, Beat, Bar) stays fixed.
        if session.dragEditMode == .slip { return "Slip" }
        if session.dragEditMode == .spot { return "Spot " + session.arrangementSnapReadout }
        return session.arrangementSnapReadout
    }

    /// The Select key's glyph: a dashed square.
    private static let selectKeyIcon = "rectangle.dashed"


    /// The zoom keys: around the playhead when it is on screen, else the middle of the lanes
    /// (`ZoomKeyAnchor`), so the regions you are looking at stay where they are.
    private func zoom(by factor: Double) {
        let box = session.arrangeScroll
        let w = max(box.lanesViewWidth, 1)
        let at = ZoomKeyAnchor.x(scroll: box.beats, pointsPerBeat: box.pointsPerBeat, width: w, playhead: clock.transport.positionBeats)
        session.setArrangementZoom(ZoomLock.once(box.map, scale: factor, at: at, width: w), width: w)
    }

    // MARK: Track headers

    private func headers(_ fit: TracksAreaFit, page: ArrangePage) -> some View {
        VStack(spacing: 0) {
            // Six keys must fit the narrow header (210 pt) with the + on the headers' 12 pt edge:
            // tighter gaps there, and pinned leading so a row that is ever too wide runs off the
            // right, never pushing the + left over the inspector.
            HStack(spacing: session.headerExpanded ? 10 : 4) {
                NewTrackButton {
                    Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(Hardware.textPrimary).frame(width: 28, height: 28)
                }
                .tourSpot(.addTrack)
                Button { session.leftPanel = .browser } label: { Image(systemName: "music.note.list").font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textPrimary) }.buttonStyle(.plain)
                    .accessibilityLabel("Show the Library")
                // Find a track by name or number (UI/TrackFocusViews.swift).
                TrackSearchKey()
                // Every Audio FX out (tap latches, hold is momentary): global FX bypass.
                FXBypassKey(height: fit.strip ? 22 : 26)
                // Mute all tracks, or unmute everything while anything is muted (global Mute).
                MuteAllKey(anyMute: session.anyMute, hasTracks: !session.project.tracks.isEmpty, height: fit.strip ? 22 : 26) { session.toggleMuteAll() }
                // Global Solo Clear / Recall; active again after clearing so the saved set can return.
                SoloAllKey(anySolo: session.anySolo, canRecall: session.canRecallSolo, height: fit.strip ? 22 : 26) { session.clearAllSolos() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: fit.strip ? CGFloat(TracksAreaFit.stripRuler) : RulerView.baseHeight)
            .background(BrushedMetal(dark: true))
            // Beside the punch ruler: Label Punch's state and menu, the same height.
            if session.project.transport.punchEnabled && !fit.strip {
                PunchRulerHeader().background(BrushedMetal(dark: true))
            }
            GeometryReader { geo in
                VStack(spacing: 0) {
                    // A collapsed stack hides its subtracks (Model/TrackStacks.swift); the
                    // numbers stay the tracks' own. A stack opening or closing keeps its rows
                    // drawn while they drop from behind the main (Model/StackFold.swift); each
                    // row carries the 2 pt gap under it (StackFoldRow).
                    let allTracks = session.project.tracks
                    let shown = shownRows(viewHeight: geo.size.height + coveredBottom, pageTop: page.anchorY)
                    let fold = session.foldArrangeRows(fit)
                    ForEach(fold.rows) { track in
                        let place = fold.places[track.id]
                        StackFoldRow(place: place, height: CGFloat(track.laneHeight), foldable: track.stackParentID != nil) {
                            Group {
                                if shown.contains(track.id) || place != nil {
                                    TrackHeaderRow(track: track, index: allTracks.firstIndex { $0.id == track.id } ?? 0, live: session.live(track.id))
                                } else {
                                    Color.clear      // far off screen: holds its place, draws nothing
                                }
                            }
                                .frame(height: track.laneHeight)
                                .modifier(DropCellRing(on: headerDropTarget == track.id))
                                // Touch and hold, then drag up / down: the track moves.
                                .trackReorderHandle(track.id, axis: .vertical) { session.arrangeReorderRows(automationLaneHeight: automationLaneHeight) }
                                // A Shift-dragged plug-in or channel strip let go here lands on this track.
                                .trackDropTarget(track.id, in: session.trackTargets)
                                .trackReorderRow(track.id, axis: .vertical, box: session.trackReorder)
                        }
                            // The main stays over its subtracks while they move behind it.
                            .zIndex(track.isStackMain ? 0.5 : 0)
                            // The rows move themselves (StackFoldRow): no fade on top when the press animates.
                            .transition(.identity)
                        if session.automationView {
                            StackFoldRow(place: place.map { StackFoldPlace(open: $0.open, before: $0.before + Double(track.laneHeight) + 2, block: $0.block) },
                                         height: CGFloat(automationLaneHeight), foldable: track.stackParentID != nil) {
                                Group {
                                    if shown.contains(track.id) || place != nil { AutomationHeaderCell(track: track) } else { Color.clear }
                                }
                                    .frame(height: automationLaneHeight)
                                    .trackReorderRow(track.id, axis: .vertical, box: session.trackReorder)
                            }
                            .transition(.identity)
                        }
                    }
                    // Stereo Out: the master channel as a track (added from +), for its fader,
                    // mute and master automation, like the master track.
                    if let master = session.drawnMasterTrack(fit) {
                        TrackHeaderRow(track: master, index: session.project.tracks.count, live: session.live(master.id))
                            .frame(height: master.laneHeight)
                            .padding(.bottom, StackFoldRow<EmptyView>.gap)
                        if session.automationView {
                            AutomationHeaderCell(track: master).frame(height: automationLaneHeight)
                                .padding(.bottom, StackFoldRow<EmptyView>.gap)
                        }
                    }
                    // + Add Track under the last header (Create New Track, as +).
                    NewTrackButton {
                        AltKeyFace(height: 44) {
                            HStack(spacing: 10) {
                                Image(systemName: "plus").font(.system(size: 18, weight: .medium))
                                Text("Add Track").font(.system(size: 17, weight: .medium))
                            }
                        }
                    }
                    .padding(.leading, 12).padding(.top, 22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                }
                // Same top-pinned layout as the lanes (see `lanes`), so a header and its clips
                // share one y however tall the area is.
                .fixedSize(horizontal: false, vertical: true)
                // The rows' own space, moving with them: a swipe across M / S keys reads the
                // finger's height here (UI/SwitchSwipeGesture.swift).
                .coordinateSpace(name: SwitchSwipeSpace.headers)
                .frame(width: geo.size.width, height: geo.size.height + coveredBottom, alignment: .topLeading)
                .modifier(ArrangeShift(scroll: session.arrangeScroll, anchorBeat: nil))
                .clipped()
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .contentShape(Rectangle()).dawMenuClip().trackDropViewport()
                // Dragging a track to the top / bottom edge scrolls the tracks (edge auto-scroll).
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { registerReorderHost(g.frame(in: .global), height: g.size.height + rulerHeight(fit), ruler: rulerHeight(fit)) }
                        .onChange(of: g.frame(in: .global)) { f in registerReorderHost(f, height: g.size.height + rulerHeight(fit), ruler: rulerHeight(fit)) }
                })
                // Library drops on the headers (Model/HeaderDrop.swift), each header its own cell
                // (it lights while a drag is over it): sounds open "Create new track with…" (Quick
                // Sampler / Sequencer Stack / Add to SEQ n / Replace Sound / Cancel) at the drop point;
                // an instrument replaces a MIDI track's instrument, else makes a new track.
                .onDrop(of: FileDrop.types, delegate: HeaderCellDrop(target: $headerDropTarget,
                                                                     track: { headerTrack(atY: $0.y + CGFloat(session.scrollY)) }) { providers, location, id in
                    FileDrop.take(providers, payload: { payload in
                        session.headerDrop(payload, onTrack: id, at: location)
                    }, files: { urls in
                        session.headerDropFiles(urls, onTrack: id, at: location)
                    })
                })
                .popover(item: Binding(get: { session.sampleDropChoice }, set: { session.sampleDropChoice = $0 }),
                         attachmentAnchor: .rect(.rect(CGRect(x: min(max(0, session.sampleDropChoice?.point.x ?? 0), max(0, geo.size.width - 1)), y: min(max(0, session.sampleDropChoice?.point.y ?? 0), max(0, geo.size.height - 1)), width: 1, height: 1))),
                         arrowEdge: .leading) { choice in
                    SampleDropChoiceView(choice: choice, session: session)
                        .paletteScene(background: false)
                }
                // A MIDI file dropped on a header: Import Tempo / Match Project Tempo there.
                .background(Color.clear.midiFileDropChoice(.headers))
            }
        }
        .background(Hardware.headerColumn)
    }

    /// The tracks drawn in full: those within a view's height above or below what is in view, plus
    /// the selected track and any lane a clip is being dragged out of. The rest keep their height
    /// as empty space and draw nothing, so scrolling a big session redraws only what can be seen
    /// (every lane and header used to redraw on each scroll step, 100+ tracks at 120 Hz).
    /// Worked out from the scroll's page (ArrangePage), so it changes only when the page does;
    /// the window reaches a page further down to cover every scroll inside the page.
    /// `viewHeight` is the Tracks area's own height on screen, never the iPad screen's: on a tall
    /// external display (Stage Manager) the window is taller than the iPad, and rows past the
    /// iPad's height would otherwise show empty.
    private func shownRows(viewHeight: CGFloat, pageTop: Double) -> Set<UUID> {
        let screen = Double(viewHeight)
        let lo = pageTop - screen, hi = pageTop + ArrangePage.quantum + 2 * screen
        var top = 0.0
        var out = Set<UUID>()
        for (t, h) in zip(session.project.arrangeTracks, session.trackRows.heights) {
            let bottom = top + h
            if bottom >= lo && top <= hi { out.insert(t.id) }
            top = bottom
        }
        if let id = session.selectedChannelID { out.insert(id) }
        out.formUnion(session.gesture.liftedLanes)
        // The lane a drag-select began on holds its drag while the lanes scroll it off screen.
        if let id = session.laneSelect?.lane { out.insert(id) }
        return out
    }

    /// The track whose header is at `y` (points from the top of the first header, scrolling
    /// included); nil below the last track.
    private func headerTrack(atY y: CGFloat) -> UUID? { session.arrangeHeaderTrack(atY: y) }

    /// The Tracks area as a place to drag a track in: where it is on screen and how to scroll it.
    private func registerReorderHost(_ frame: CGRect, height: CGFloat, ruler: CGFloat) {
        let box = session.trackReorder
        if let h = box.verticalHost, h.frame() == frame { return }
        let s = session
        box.verticalHost = ReorderScrollHost(frame: { frame }, scrollBy: { [weak s] d in
            guard let s else { return 0 }
            // The same limits as a two-finger scroll over the lanes (scrollTracks).
            var rows = s.trackRows
            rows.view = Double(height - ruler)
            let old = s.scrollY
            s.scrollY = rows.clamped(old + d)
            return s.scrollY - old
        })
    }

    /// Two fingers over the lanes, or over the full-height headers: up / down through the tracks
    /// (headers and lanes move together), never past the last one. Over shrunk headers the same
    /// fingers move the focus instead (focusStep).
    private func scrollTracks(dy: CGFloat, areaHeight: CGFloat, fit: TracksAreaFit) {
        var rows = session.trackRows
        rows.view = Double(areaHeight - rulerHeight(fit))
        session.scrollY = rows.clamped(session.scrollY - Double(dy))
    }

    // MARK: Ruler and lanes

    private func lanes(size: CGSize, fit: TracksAreaFit, page: ArrangePage,
                       backdropLeading: CGFloat, backdropBottom: CGFloat) -> some View {
        // One beat ↔ x mapping for the ruler, the grid, every region and the playhead
        // (Model/Timeline.swift), so they line up at every zoom.
        // The lanes are drawn from the page's start (`anchor`) and `pageWidth` wide, and moved by
        // the rest of the scroll as one piece (ArrangeShift). The ruler, the grids and the
        // playhead are drawn on the screen with the live scroll (`ArrangeLive`).
        let pageMap = page.map
        let map = ArrangementBackdropGeometry.drawingMap(pageMap, leading: backdropLeading)
        let anchor = map.startBeat
        let ppb = map.pointsPerBeat
        let bpb = session.beatsPerBar
        let visibleBeats = pageMap.visibleBeats(width: size.width)
        let nominalPageWidth = CGFloat(ArrangePage.laneWidth(screen: Double(size.width)))
        let pageWidth = nominalPageWidth + backdropLeading
        let drawingWidth = size.width + backdropLeading
        let drawingHeight = size.height + backdropBottom
        let drawingRowsHeight = max(0, drawingHeight - rulerHeight(fit))
        let scroll = session.arrangeScroll
        // Zoom: horizontal keeps the beat under the fingers / pointer (`anchorX`, points from the
        // lanes' left edge) under them for the whole pinch (ZoomLock: the beat is taken when the
        // pinch starts and follows the fingers), and nothing else moves the view; vertical
        // changes every lane's height.
        let zoom: (CGFloat, Bool, CGFloat) -> Void = { scale, horizontal, anchorX in
            if horizontal {
                let box = session.arrangeScroll
                box.handMoved()
                if clock.transport.playing { session.arrangeFollowPause.scrolled() }
                let next = session.touchPinchActive
                    ? box.zoomLock.step(box.map, scale: Double(scale), at: Double(anchorX), width: Double(size.width))
                    : ZoomLock.once(box.map, scale: Double(scale), at: Double(anchorX), width: Double(size.width))
                session.setArrangementZoom(next, width: Double(size.width))
            } else if scale != 1 {
                session.scaleLaneHeights(by: Double(scale))   // every track evenly
            }
        }
        let zoomEnded = { session.arrangeScroll.zoomLock.end() }
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ArrangeLive(scroll: scroll) { live in
                    RulerView(map: live, beatsPerBar: bpb, snap: session.arrangeSnap, width: size.width,
                              loop: session.project.transport, height: fit.strip ? CGFloat(TracksAreaFit.stripRuler) : RulerView.baseHeight)
                }
                .tourSpot(.ruler)
                // Label Punch's own ruler, its own row under the bar ruler (not in the focus strip).
                if session.project.transport.punchEnabled && !fit.strip {
                    ArrangeLive(scroll: scroll) { live in
                        PunchRulerView(map: live, beatsPerBar: bpb, width: size.width, transport: session.project.transport)
                    }
                }
                ZStack(alignment: .topLeading) {
                    // Settings › App › View › Grid Lines › Placement: Background (behind the
                    // regions, here) or Foreground (over them, below).
                    if AppSettings.shared.gridPlacement == .background {
                        ArrangeLive(scroll: scroll) { live in
                            GridView(map: ArrangementBackdropGeometry.drawingMap(live, leading: backdropLeading),
                                     beatsPerBar: bpb, snap: session.arrangeSnap)
                        }
                    }
                    let shown = shownRows(viewHeight: drawingHeight, pageTop: page.anchorY)
                    let fold = session.foldArrangeRows(fit)
                    VStack(spacing: 0) {
                        // Each row carries the 2 pt gap under it; a stack opening or closing keeps
                        // its rows drawn while they drop from behind the main (StackFoldRow).
                        ForEach(fold.rows) { track in
                            let place = fold.places[track.id]
                            StackFoldRow(place: place, height: CGFloat(track.laneHeight), foldable: track.stackParentID != nil) {
                                Group {
                                    if shown.contains(track.id) || place != nil {
                                        TrackLaneView(track: track, width: pageWidth, startBeat: anchor, pointsPerBeat: ppb,
                                                      backdropLeading: backdropLeading,
                                                 onRename: { region in
                                                     renameTarget = (region.id, track.id, region.name)
                                                     renameText = region.name
                                                     showRename = true
                                                 })
                                    } else {
                                        Color.clear      // far off screen: holds its place, draws nothing
                                    }
                                }
                                    .frame(height: track.laneHeight)
                                    .trackDropTarget(track.id, in: session.trackTargets)
                                    .trackReorderRow(track.id, axis: .vertical, box: session.trackReorder)
                            }
                                // The lane a clip is dragged out of sits over the others, so the
                                // clip is seen landing on the track above or below.
                                // A stack's main stays over its subtracks while they drop down
                                // from behind it or slide back up behind it.
                                .zIndex(session.gesture.liftedLanes.contains(track.id) ? 1 : (track.isStackMain ? 0.5 : 0))
                                // The rows move themselves (StackFoldRow): no fade on top when the press animates.
                                .transition(.identity)
                            if session.automationView {
                                StackFoldRow(place: place.map { StackFoldPlace(open: $0.open, before: $0.before + Double(track.laneHeight) + 2, block: $0.block) },
                                             height: CGFloat(automationLaneHeight), foldable: track.stackParentID != nil) {
                                    Group {
                                        if shown.contains(track.id) || place != nil {
                                            AutomationLaneView(track: track, width: pageWidth, startBeat: anchor, pointsPerBeat: ppb, edge: session.tracksAutomationScroll)
                                        } else { Color.clear }
                                    }
                                        .frame(height: automationLaneHeight)
                                        .trackReorderRow(track.id, axis: .vertical, box: session.trackReorder)
                                }
                                .transition(.identity)
                            }
                        }
                        if let master = session.drawnMasterTrack(fit) {
                            // The master holds no regions; its lane is the output's timeline.
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Analog.graphite.opacity(0.6))
                                // Stays at the screen's left edge while the lane moves under it.
                                Text("STEREO OUT").font(.system(size: 10, weight: .bold)).kerning(1.5)
                                    .foregroundStyle(Hardware.textSecondary).padding(.leading, 10)
                                    .modifier(ArrangePin(scroll: scroll, anchorBeat: anchor, pageScale: ppb))
                            }
                            .frame(width: pageWidth, height: master.laneHeight)
                            .onTapGesture { session.select(master.id) }
                            .padding(.bottom, StackFoldRow<EmptyView>.gap)
                            if session.automationView {
                                AutomationLaneView(track: master, width: pageWidth, startBeat: anchor, pointsPerBeat: ppb, edge: session.tracksAutomationScroll)
                                    .frame(height: automationLaneHeight)
                                    .padding(.bottom, StackFoldRow<EmptyView>.gap)
                            }
                        }
                        // Empty space under the last track (a drop target); a fixed height so the
                        // stack keeps its natural size (see below).
                        Rectangle().fill(Color.clear).frame(width: pageWidth).frame(height: max(120, drawingHeight)).contentShape(Rectangle())
                            // Pointer drag here draws the drag-select box too (an empty song
                            // is all this space); a click clears the selection.
                            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(RubberBandDrag.space))
                                .updating($emptyRangeDragLive) { _, live, _ in live = PressDown.isDown }
                                .onChanged { g in
                                    guard PressDown.isDown, session.activeTool(.tracks) == .pointer else { return }
                                    RubberBandDrag.changed(g, session: session, kind: .box, lane: nil)
                                }
                                .onEnded { g in RubberBandDrag.ended(session, lane: nil, at: g.location) })
                            .onChange(of: emptyRangeDragLive) { live in
                                if !live { RubberBandDrag.cancelAbandoned(session, lane: nil) }
                            }
                            .simultaneousGesture(SpatialTapGesture().onEnded { e in
                                guard RubberBandDrag.mayTap(session) else { return }
                                if session.activeTool(.tracks) == .marquee {
                                    session.tapTracksMarquee(atBeat: max(0, map.beat(at: e.location.x)))
                                } else {
                                    session.arrangeScroll.preservesSelectionViewport = false
                                    session.selectedRegionID = nil; session.tracksMarquee = nil
                                }
                            })
                            .onContinuousHover { phase in
                                if case .active(let p) = phase { session.arrangeMenuBeat = max(0, map.beat(at: p.x)) }
                            }
                            .dawContextMenu { ArrangementMenu(trackID: nil) }
                            .onDrop(of: FileDrop.types, isTargeted: nil) { providers, location in
                                session.takeArrangementDrop(providers, onTrack: nil, atBeat: session.snapBeat(max(0, map.beat(at: location.x))),
                                                            point: location, place: .space)
                            }
                            .midiFileDropChoice(.space)
                    }
                    // The box follows the song content; gestures below read the stationary
                    // editing viewport instead, not this moving or overscanned page.
                    .fixedSize(horizontal: false, vertical: true)
                    .offset(x: -backdropLeading)
                    .frame(width: nominalPageWidth, alignment: .topLeading)
                    .overlay(alignment: .topLeading) {
                        RubberBandBox(startBeat: page.anchorBeat, pointsPerBeat: ppb).allowsHitTesting(false)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .modifier(ArrangeShift(scroll: scroll, anchorBeat: page.anchorBeat, pageScale: ppb))
                    .offset(x: backdropLeading)
                    // Grid Lines in the Foreground: drawn over the regions, taking no touches
                    // (a decoration on purpose, listed in docs/STATUS.md).
                    if AppSettings.shared.gridPlacement == .foreground {
                        ArrangeLive(scroll: scroll) { live in
                            GridView(map: ArrangementBackdropGeometry.drawingMap(live, leading: backdropLeading),
                                     beatsPerBar: bpb, snap: session.arrangeSnap)
                        }
                            .allowsHitTesting(false)
                    }
                    // While the cycle (or Label Punch) band is dragged, its two locators run down
                    // through the lanes as thin lines where it will land; they take no touches and go when the drag ends.
                    // The view watches only the drag box, so the lanes never redraw for it.
                    ArrangeLive(scroll: scroll) { live in
                        LocatorLines(drag: session.loopDrag, map: ArrangementBackdropGeometry.drawingMap(live, leading: backdropLeading))
                    }
                        .allowsHitTesting(false)
                }
                // A fixed size, not maxHeight: .infinity. The lanes stack above is taller than the
                // area on purpose (tracks + a screen of empty drop space); a flexible frame reports
                // that taller size, the VStack then overflowed, got centred, and pushed the ruler
                // (cycle band, bar numbers) up off the top of the screen (user's bug).
                .frame(width: drawingWidth, height: drawingRowsHeight, alignment: .topLeading)
                .clipped()
                .offset(x: -backdropLeading)
                // Actual editing/drop viewport, not the glass's draw-only overscan.
                .frame(width: size.width, height: max(0, size.height - rulerHeight(fit)), alignment: .topLeading)
                .coordinateSpace(name: RubberBandDrag.space)
                .contentShape(Rectangle()).dawMenuClip().trackDropViewport()
            }
            // Past the Song End marker: shaded over the rulers and the lanes (Model/SongEnd.swift).
            let barRuler = fit.strip ? CGFloat(TracksAreaFit.stripRuler) : RulerView.baseHeight
            let songBars = session.project.lengthBars, metre = session.project.timeSignature.beatsPerBar
            ArrangeLive(scroll: scroll) { live in
                SongEndShade(drag: session.loopDrag, map: ArrangementBackdropGeometry.drawingMap(live, leading: backdropLeading),
                             bars: songBars, beatsPerBar: metre, width: drawingWidth, height: drawingHeight)
                    .offset(x: -backdropLeading)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
            }
            ArrangeLive(scroll: scroll) { live in
                PlayheadView(map: live, width: size.width, height: size.height, rulerHeight: barRuler, lanesTop: rulerHeight(fit),
                             backdropLeading: backdropLeading, backdropBottom: backdropBottom)
            }
            // The Song End flag in the scrub strip, over the playhead so it can always be grabbed.
            ArrangeLive(scroll: scroll) { live in
                SongEndFlag(drag: session.loopDrag, map: live, bars: songBars, beatsPerBar: metre,
                            rowTop: RulerView.scrubTop(for: barRuler), rowHeight: barRuler - RulerView.scrubTop(for: barRuler), width: size.width)
            }
            // The only cycle gesture target is topmost, full-width and exactly as
            // tall as the numbered cycle row. The playhead never steals either end.
            ArrangeLive(scroll: scroll) { live in
                CycleRangeDragSurface(map: live, width: size.width,
                                     height: CycleRulerGeometry.cycleHeight(for: barRuler),
                                     transport: session.project.transport)
            }
            ArrangeFollower(visibleBeats: visibleBeats)
            // Two-finger scroll and pinch zoom sit over everything but take no single touches.
            TracksGestures(
                pan: { dx, dy in
                    if abs(dx) > 2, clock.transport.playing { session.arrangeFollowPause.scrolled() }   // scrolling pauses Catch for a moment
                    if dx != 0 || dy != 0 { session.arrangeScroll.handMoved() }   // clip drags under it are scrolls
                    session.scrollBeats = BeatMap.scrollAfterPan(start: session.scrollBeats, by: Double(dx) / max(session.arrangeScroll.pointsPerBeat, 1e-9))
                    scrollTracks(dy: dy, areaHeight: size.height, fit: fit)
                },
                pinch: zoom,
                pinchEnded: zoomEnded,
                touchHold: { p in session.showTouchToolBubble(.tracks, at: p) },
                touchPinch: { on in
                    session.touchPinchActive = on
                    if on { RubberBandDrag.interrupt(session) }
                },
                touchScroll: { on in
                    session.touchScrollActive = on
                    if on { RubberBandDrag.interrupt(session) }
                },
                optionScroll: { session.optionScrolled() },
                wheel: { ClipGainWheel.take($0, window: .tracks, session: session) })
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        // The playhead's drag reads this space (x from the lanes' left edge).
        .coordinateSpace(name: PlayheadView.space)
        .onAppear {
            session.arrangeScroll.lanesViewWidth = Double(size.width)
            session.clampArrangeScroll()
        }
        .onChange(of: size.width) { w in
            session.arrangeScroll.lanesViewWidth = Double(w)
            session.clampArrangeScroll()
        }
        .onChange(of: session.project.lengthBars) { _ in session.clampArrangeScroll() }
        .onChange(of: session.project.timeSignature.beatsPerBar) { _ in session.clampArrangeScroll() }
        // Trackpad / touchpad pinch: spread to zoom in, pinch to zoom out, around the pointer
        // (Shift: track height too). Touch-screen pinches stay with TracksGestures, which reads the
        // finger angle; this one skips while a touch pinch is running so they never double up.
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { value in
                    guard !session.touchPinchActive else { trackpadScale = nil; return }
                    if trackpadScale == nil { zoomEnded() }   // a new pinch takes a new anchor
                    let last = trackpadScale ?? 1
                    trackpadScale = value
                    let step = value / max(last, 0.0001)
                    // The pointer when it is over the lanes; before the first hover (a pinch that
                    // starts the session) the zoom keys' anchor, so the pinch is never dropped.
                    let box = session.arrangeScroll
                    let pointerX = session.lanePointerX ?? CGFloat(ZoomKeyAnchor.x(
                        scroll: box.beats, pointsPerBeat: box.pointsPerBeat,
                        width: Double(size.width), playhead: clock.transport.positionBeats))
                    let anchor = min(max(pointerX, 0), size.width)
                    // Pinch zooms time; Shift + pinch zooms time and track height together.
                    zoom(step, true, anchor)
                    if Trackpad.pinchAxes(shift: session.shiftHeld).vertical { zoom(step, false, anchor) }
                }
                .onEnded { _ in trackpadScale = nil; zoomEnded() })
        // Where the pointer is, so the ⌥ tool pie opens centred on it.
        .cursorEditorSurface(.tracks)
        // ...and in the lanes' own space, the anchor for trackpad zoom.
        .onContinuousHover { phase in
            if case .active(let p) = phase { session.lanePointerX = p.x } else { session.lanePointerX = nil }
        }
    }
}

/// Follow Playhead for the Tracks area: watches the clock (only this tiny view redraws at the
/// display rate) and turns the page when the playhead runs off the right edge.
private struct ArrangeFollower: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let visibleBeats: Double
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var catcher = PlayheadCatch()

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onReceive(clock.playheadPosition.$value) { t in
                // Catch can resume after the ordinary grace period, but not while the actual
                // box or marquee is being drawn, even when the finger holds still for a while.
                let rangeActive = session.laneSelect?.pressAt == PressDown.downAt && PressDown.isDown
                let paused = rangeActive || !session.arrangeFollowPause.following()
                if let to = catcher.scroll(for: t, on: session.followArrange, paused: paused,
                                           scroll: session.scrollBeats, visible: visibleBeats) {
                    session.scrollBeats = to
                }
            }
            // Turning Catch on brings the playhead into view straight away, playing or not.
            .onChange(of: session.followArrange) { on in
                guard on, let to = Session.followScroll(scroll: session.scrollBeats, visible: visibleBeats,
                                                        playhead: clock.transport.positionBeats) else { return }
                session.scrollBeats = to
            }
    }
}

/// The divider between the track headers and the lanes. It has no free
/// drag: a tap, or a quick drag right / left, switches the headers between their two fixed
/// sizes (wide and narrow).
private struct HeaderWidthToggle: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var handled = false

    var body: some View {
        ZStack {
            Rectangle().fill(Hardware.rulerFill)
            Capsule().fill(Hardware.textSecondary).frame(width: 4, height: 44)
        }
        .frame(width: 12)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard pressGate.admit(g.startLocation) else { return }
                    // Switch as soon as the flick is clear, so it feels immediate.
                    guard !handled, abs(g.translation.width) > 12 else { return }
                    handled = true
                    let open = Session.headerExpandedAfterDrag(Double(g.translation.width), wasExpanded: session.headerExpanded)
                    Motion.run(.panel) { session.setHeaderExpanded(open) }
                }
                .onEnded { g in
                    guard pressGate.end(g.startLocation) else { return }
                    defer { handled = false }
                    guard !handled else { return }
                    // A tap (or a drag too small to count): toggle.
                    let open = Session.headerExpandedAfterDrag(Double(g.translation.width), wasExpanded: session.headerExpanded)
                    Motion.run(.panel) { session.setHeaderExpanded(open) }
                })
        .accessibilityElement()
        .accessibilityLabel(session.headerExpanded ? "Narrow the track headers" : "Widen the track headers")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { Motion.run(.panel) { session.toggleHeaderWidth() } }
    }
}

extension TracksAreaView {
    /// The Save Patch box's line: a stack main saves its whole stack (Model/TrackStackPatches.swift).
    func savePatchMessage(_ ids: [UUID]) -> String {
        let stacks = ids.filter { session.project.track($0)?.isStackMain == true }.count
        if ids.count > 1 {
            return stacks > 0
                ? "Saves one patch for each selected track (name – track). A stack saves as one track stack patch: main, subtracks, instruments, plug-ins, sends, auxes and routing."
                : "Saves one patch for each selected track (name – track): instrument, MIDI FX, Audio FX and console settings."
        }
        return stacks > 0
            ? "Saves the whole stack as one track stack patch: the main and every subtrack with their instruments, MIDI FX, Audio FX, Efx Rack, console, sends, auxes and routing."
            : "Saves this track's instrument, MIDI FX, Audio FX and console settings."
    }
}

// MARK: - Scrolling by moving, not rebuilding (Model/Timeline.swift › ArrangePage)

/// Moves the Tracks area's drawn lanes (or headers, `anchorBeat` nil: up / down only) by the live
/// scroll. Only this offset follows each scroll step; what it moves is rebuilt on a new page.
struct ArrangeShift: ViewModifier {
    @ObservedObject var scroll: ArrangeScroll
    /// The beat the lanes are drawn from (the page's start); nil = no sideways move.
    let anchorBeat: Double?
    var pageScale: Double? = nil

    func body(content: Content) -> some View {
        // Use the scale of the content being translated, not a newer live zoom value.
        let x: CGFloat = anchorBeat.map { a in -CGFloat((max(0, scroll.beats) - a) * (pageScale ?? scroll.pointsPerBeat)) } ?? 0
        content.offset(x: x, y: -CGFloat(scroll.y))
    }
}

/// Keeps a label inside a moving lane at the same place on screen (the lane's name, STEREO OUT):
/// the opposite of the lane's sideways move.
struct ArrangePin: ViewModifier {
    @ObservedObject var scroll: ArrangeScroll
    let anchorBeat: Double
    let pageScale: Double

    func body(content: Content) -> some View {
        content.offset(x: CGFloat(max(0, (max(0, scroll.beats) - anchorBeat) * pageScale)))
    }
}

/// Draws its content with the live scroll's beat map (the ruler, the grid, the playhead): these
/// small views redraw on every scroll step, the lanes don't.
struct ArrangeLive<Content: View>: View {
    @ObservedObject var scroll: ArrangeScroll
    let content: (BeatMap) -> Content
    init(scroll: ArrangeScroll, @ViewBuilder content: @escaping (BeatMap) -> Content) {
        self.scroll = scroll
        self.content = content
    }
    var body: some View { content(scroll.map) }
}

/// Library drags over the track headers: the header under the finger is the target cell
/// (`target`, lit by DropCellRing) and gets the drop.
private struct HeaderCellDrop: DropDelegate {
    @Binding var target: UUID?
    let track: (CGPoint) -> UUID?
    let perform: ([NSItemProvider], CGPoint, UUID?) -> Bool

    func dropEntered(info: DropInfo) { target = track(info.location) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let id = track(info.location)
        if id != target { target = id }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { target = nil }

    func performDrop(info: DropInfo) -> Bool {
        let id = track(info.location)
        target = nil
        return perform(info.itemProviders(for: FileDrop.types), info.location, id)
    }
}

/// The accent ring on a header cell while a Library drag is over it (drawn inside the cell,
/// never hit-tested).
private struct DropCellRing: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content.overlay {
            if on {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Hardware.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Explicitly consumes the published page so zoom invalidation cannot reuse stale lane geometry.
private struct ArrangePageReader<Content: View>: View {
    @ObservedObject var page: ArrangePageBox
    @ViewBuilder let content: (ArrangePage) -> Content
    var body: some View { content(page.value) }
}

/// Snap menu › Audio Edits › Snap to Zero Crossings: watches only the settings it shows, so the
/// Tracks area doesn't redraw for other settings.
private struct ZeroCrossingMenuItem: View {
    @ObservedObject private var app = AppSettings.shared

    var body: some View {
        Button { app.snapToZeroCrossings.toggle() } label: {
            if app.snapToZeroCrossings { MenuCheckedLabel("Snap to Zero Crossings") } else { Text("Snap to Zero Crossings") }
        }
    }
}
