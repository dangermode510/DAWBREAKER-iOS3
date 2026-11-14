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
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showImporter = false
    /// The header a Library drag is over: that one cell lights (HeaderCellDrop).
    @State private var headerDropTarget: UUID? = nil
    /// The trackpad pinch's last scale, so each change applies only its own step.
    @State private var trackpadScale: CGFloat? = nil
    /// The lanes' width, for the zoom keys (they zoom around the playhead or the middle).
    @State private var renameTarget: (region: UUID, track: UUID, name: String)? = nil
    @State private var renameText = ""
    @State private var showRename = false
    @State private var trackRenameText = ""
    @State private var patchNameText = ""

    /// The ruler column grows by Label Punch's own punch ruler while it is on (UI/PunchRuler.swift);
    /// in the focus strip (Model/TrackFocus.swift › TracksAreaFit) it is the slim bar ruler alone.
    private func rulerHeight(_ fit: TracksAreaFit) -> CGFloat {
        fit.strip ? CGFloat(TracksAreaFit.stripRuler) : RulerView.height(punch: session.project.transport.punchEnabled)
    }

    /// Function buttons and ruler as they show with room to spare (both themes).
    static func barsHeight(punch: Bool) -> CGFloat {
        functionBarHeight(alt: ShellTheme.isAlternate) + RulerView.height(punch: punch)
    }

    // The toolbar watches the session only. The headers and lanes below it watch the scroll in
    // whole pages (Model/Timeline.swift › ArrangePage) and the drag box (Model/GestureBox.swift):
    // a scroll step moves them as one piece (ArrangeShift) and redraws only the ruler, the grid
    // and the playhead; they are rebuilt only when the scroll crosses into another page.
    //
    // However many windows are open, the focused track stays in view: the
    // fit for the area's height (TracksAreaFit) shrinks the focused row, and with less room
    // still turns the area into the focus strip (no function buttons, slim ruler, one row).
    var body: some View {
        let _ = session.structureVersion
        GeometryReader { geo in
            let area = Double(geo.size.height)
            let fit = session.tracksFit(area: area)
            VStack(spacing: 0) {
                if !fit.strip {
                    Group { if ShellTheme.isAlternate { altToolbar } else { toolbar } }
                        .tourSpot(.functionButtons)
                        .transition(.folderDrop)
                }
                Watching(session.arrangeScroll.page) { Watching(session.gesture) { pagedArea(fit) } }
            }
            .motion(.dock, value: fit)
            // The rows' height (track search, Select Track, the one-track view) and keeping the
            // focused track in view whenever windows open, close or resize, or the focus moves.
            .onAppear { layOut(area: area, fit: fit) }
            .onChange(of: area) { layOut(area: $0, fit: session.tracksFit(area: $0)) }
            .onChange(of: fit) { layOut(area: area, fit: $0) }
            .onChange(of: session.selectedChannelID) { _ in keepFocusInView() }
        }
        .background(Hardware.surround)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                let target = session.selectedChannelID.flatMap { id in session.project.track(id)?.kind == .audio ? id : nil }
                let beat = clock.transport.positionBeats
                // Brought down from iCloud off the main thread first (Model/FileLoading.swift).
                FileLoading.whenLocal([url], bookmark: nil) { ready in
                    if let url = ready.first { session.importAudio(from: url, trackID: target, atBeat: beat) }
                }
            }
        }
        .alert("Track name", isPresented: Binding(get: { session.renameTrackRequest != nil }, set: { if !$0 { session.renameTrackRequest = nil } })) {
            TextField("Name", text: $trackRenameText)
            // Several tracks selected: they all take the name, numbered (NAME 1, NAME 2 …).
            Button("Rename") { if let id = session.renameTrackRequest { session.renameTracks(session.menuTracks(for: id), trackRenameText) }; session.renameTrackRequest = nil }
            Button("Cancel", role: .cancel) { session.renameTrackRequest = nil }
        }
        .onChange(of: session.renameTrackRequest) { id in trackRenameText = id.flatMap { session.project.track($0)?.name } ?? "" }
        .alert("Save patch", isPresented: Binding(get: { session.savePatchTracksRequest != nil }, set: { if !$0 { session.savePatchTracksRequest = nil } })) {
            TextField("Patch name", text: $patchNameText)
            Button("Save") { if let ids = session.savePatchTracksRequest { session.saveTrackPatches(ids, name: patchNameText) }; session.savePatchTracksRequest = nil }
            Button("Cancel", role: .cancel) { session.savePatchTracksRequest = nil }
        } message: {
            Text(savePatchMessage(session.savePatchTracksRequest ?? []))
        }
        .onChange(of: session.savePatchTracksRequest) { ids in patchNameText = ids?.first.flatMap { session.project.track($0)?.name } ?? "" }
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
        box.areaHeight = area
        box.rowsViewHeight = max(0, area - Double(fit.strip ? 0 : Self.functionBarHeight(alt: ShellTheme.isAlternate)) - Double(rulerHeight(fit)))
        keepFocusInView()
    }

    /// Glides the rows so the focused track is in view, when it is not.
    private func keepFocusInView() {
        guard let y = session.focusedTrackScroll() else { return }
        Motion.run(.dock) { session.scrollY = y }
    }

    @ViewBuilder private func pagedArea(_ fit: TracksAreaFit) -> some View {
        let _ = session.structureVersion
        GeometryReader { geo in
                let headerWidth = CGFloat(session.headerWidth)
                HStack(spacing: 0) {
                    headers(fit)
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
                            touchPinch: { on in session.touchPinchActive = on },
                            touchScroll: { on in session.touchScrollActive = on },
                            optionScroll: { session.optionScrolled() },
                            stepsFocus: fit.headersStepFocus,
                            focusStep: { n in session.stepTrack(by: n) }))
                    HeaderWidthToggle()
                    lanes(size: CGSize(width: geo.size.width - headerWidth - 8, height: geo.size.height), fit: fit)
                }
            }
    }

    // MARK: Local toolbar (tool matrix)

    /// The edit bar: the full row; in a narrower window the scale keys take short labels; when
    /// even that is too wide the row scrolls sideways (keys never overlap or shrink).
    private var toolbar: some View {
        ViewThatFits(in: .horizontal) {
            toolbarRow(compact: false)
            toolbarRow(compact: true)
            ScrollView(.horizontal, showsIndicators: false) { toolbarRow(compact: true) }
        }
        .frame(height: TracksAreaView.toolbarHeight)
        .background(BrushedMetal(dark: true))
    }

    private func toolbarRow(compact: Bool) -> some View {
        HStack(spacing: 8) {
            // Tracks (header density) · regions · automation (connected nodes).
            HStack(spacing: 2) {
                iconKey("list.bullet", lit: session.headerWidth >= 300) { Motion.run(.panel) { session.toggleHeaderWidth() } }
                iconKey("rectangle", lit: !session.automationView) { session.automationView = false }
                iconKey("point.topleft.down.to.point.bottomright.curvepath", lit: session.automationView) { session.automationView.toggle() }
            }
            Spacer()
            // Select (function buttons): taps add tracks and regions to the selection.
            iconKey(Self.selectKeyIcon, lit: session.trackSelectMode) { session.toggleTrackSelectMode() }
                .accessibilityLabel("Select")
            // Tool matrix: pointer · paint · trim · loop · scissors · stretch
            HStack(spacing: 2) {
                iconKey("cursorarrow", lit: session.trackTool == .pointer && session.tracksTool == .pointer) {
                    session.trackTool = .pointer; session.setTool(.pointer, window: .tracks)
                }
                // Paint: a region on every snap step a drag passes (tap again for the Pointer).
                iconKey(EditTool.paint.symbol, lit: session.tracksTool == .paint) {
                    session.setTool(session.tracksTool == .paint ? .pointer : .paint, window: .tracks)
                }
                .accessibilityLabel("Paint")
                Button { session.trackTool = .pointer } label: {
                    GlyphKey(lit: session.trackTool == .pointer, width: 71, height: TracksAreaView.toolbarHeight) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.left.and.right.square").font(.system(size: TracksAreaView.toolbarIconSize, weight: .regular))
                            Text("Trim").font(.system(size: 14, weight: .medium))
                        }
                    }
                }.buttonStyle(.plain)
                iconKey("arrow.triangle.2.circlepath", lit: session.trackTool == .loop) { session.trackTool = .loop }
                iconKey("scissors", lit: session.trackTool == .split) { session.trackTool = .split }
                iconKey("arrow.left.and.right", lit: session.trackTool == .stretch) { session.trackTool = session.trackTool == .stretch ? .pointer : .stretch }
            }
            Menu {
                Button("Import audio file…") { showImporter = true }
                Button("New MIDI region at playhead") {
                    guard let id = session.selectedChannelID, session.project.track(id)?.kind == .midi else { session.flash("SELECT A MIDI TRACK FIRST"); return }
                    session.addMidiRegion(trackID: id, atBeat: clock.transport.positionBeats)
                }
                Button("New audio track") { session.addTrack(kind: .audio) }
                Button("New MIDI track") { session.addTrack(kind: .midi) }
                if let rid = session.selectedRegionID {
                    Divider()
                    Button("Delete region", role: .destructive) {
                        if let t = session.project.tracks.first(where: { $0.region(rid) != nil }) { session.deleteRegion(rid, trackID: t.id) }
                    }
                }
            } label: {
                GlyphKey(icon: "doc.on.doc", lit: false, width: TracksAreaView.toolbarKeyWidth, height: TracksAreaView.toolbarHeight, iconSize: TracksAreaView.toolbarIconSize)
            }
            Spacer()
            // Snap
            Menu {
                SnapMenuItems(selection: $session.arrangeSnap, includeMain: false) { v in
                    v.readout(beatsPerBar: session.beatsPerBar, lineBeats: session.arrangementLineBeats)
                }
            } label: {
                // Line (the default) reads out what the zoom has made it, live while you pinch
                // or spread on the trackpad: Bar, 1/2, 1/4, 1/8, 1/16 … (Smart snap).
                // Fixed width so the readout changing never shifts the keys beside it.
                VStack(spacing: 0) {
                    Text("Snap").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                    HStack(spacing: 3) {
                        Text(snapLabel).font(.system(size: 14, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary)
                    }
                }
                .frame(width: 106)
            }
            // Snap to Scale (key and scale menu) · Map to White · Reject Out.
            ScaleSnapControls(compact: compact)
            // Follow Playhead (Catch): the Tracks area pages with the playhead while playing.
            iconKey("arrow.right.to.line", lit: session.followArrange) { session.followArrange.toggle() }
                .accessibilityLabel(session.followArrange ? "Follow playhead on" : "Follow playhead off")
            iconKey("ellipsis", lit: false) { session.flash("MORE — ZOOM: PINCH THE LANES; − / + KEYS: CMD − / CMD =") }
        }
        .padding(.horizontal, 10)
        .frame(height: TracksAreaView.toolbarHeight)
    }

    /// Slim edit bar (was 44 pt, then 32; now 37 with glyphs about 15 % bigger); its keys are
    /// bare glyphs, each the full bar height to touch.
    static let toolbarHeight: CGFloat = 37
    static let toolbarIconSize: CGFloat = 15
    static let toolbarKeyWidth: CGFloat = 39
    /// The Alternate theme's function buttons row.
    static let altToolbarHeight: CGFloat = 60
    static func functionBarHeight(alt: Bool) -> CGFloat { alt ? altToolbarHeight : toolbarHeight }

    // MARK: Alternate toolbar (UI/ShellTheme.swift)

    /// No window title (the keys take that room): header size, regions, automation · Select · Pointer, Pencil, Paint, Trim, Loop, Scissors, Stretch,
    /// Text · Snap · the file menu · Follow · zoom · Snap to Scale, key, Map to White, Reject Out. Every key of the Classic toolbar is here
    /// (2026-11-04). When the window is too narrow for the row it scrolls sideways.
    private var altToolbar: some View {
        ViewThatFits(in: .horizontal) {
            altToolbarRow(compact: false)
            altToolbarRow(compact: true)
            ScrollView(.horizontal, showsIndicators: false) { altToolbarRow(compact: true) }
        }
        .frame(height: Self.altToolbarHeight)
        .background(Hardware.surround)
    }

    private func altToolbarRow(compact: Bool) -> some View {
        let k: CGFloat = compact ? 40 : 48
        return HStack(spacing: compact ? 6 : 10) {
            HStack(spacing: 4) {
                AltIconKey(icon: "list.bullet", lit: session.headerWidth >= 300, width: k, height: 40, name: "Wide track headers") {
                    Motion.run(.panel) { session.toggleHeaderWidth() }
                }
                AltIconKey(icon: "rectangle", lit: !session.automationView, width: k, height: 40, name: "Regions") { session.automationView = false }
                AltIconKey(icon: "point.topleft.down.to.point.bottomright.curvepath", lit: session.automationView, width: k, height: 40, name: "Automation") { session.automationView.toggle() }
            }
            AltRule()
            // Select (function buttons): taps add tracks and regions to the selection.
            AltIconKey(icon: Self.selectKeyIcon, lit: session.trackSelectMode, width: k, height: 40, name: "Select") { session.toggleTrackSelectMode() }
            HStack(spacing: 4) {
                AltIconKey(icon: "cursorarrow", lit: session.tracksTool == .pointer && session.trackTool == .pointer, width: k, height: 40, name: "Pointer") {
                    session.trackTool = .pointer; session.setTool(.pointer, window: .tracks)
                }
                AltIconKey(icon: "pencil", lit: session.tracksTool == .pencil, width: k, height: 40, name: "Pencil") { session.setTool(.pencil, window: .tracks) }
                AltIconKey(icon: EditTool.paint.symbol, lit: session.tracksTool == .paint, width: k, height: 40, name: "Paint") { session.setTool(.paint, window: .tracks) }
                AltIconKey(icon: "arrow.left.and.right.square", lit: session.trackTool == .pointer && session.tracksTool == .pointer, width: k, height: 40, name: "Trim") { session.trackTool = .pointer }
                AltIconKey(icon: "arrow.triangle.2.circlepath", lit: session.trackTool == .loop, width: k, height: 40, name: "Loop") { session.trackTool = .loop }
                AltIconKey(icon: "scissors", lit: session.trackTool == .split, width: k, height: 40, name: "Scissors") { session.trackTool = .split }
                AltIconKey(icon: "arrow.left.and.right", lit: session.trackTool == .stretch, width: k, height: 40, name: "Stretch") { session.trackTool = session.trackTool == .stretch ? .pointer : .stretch }
            }
            AltRule()
            if !compact { Text("Snap").font(.system(size: 16)).foregroundStyle(Hardware.textPrimary) }
            Menu {
                SnapMenuItems(selection: $session.arrangeSnap, includeMain: false) { v in
                    v.readout(beatsPerBar: session.beatsPerBar, lineBeats: session.arrangementLineBeats)
                }
            } label: { AltDropdownFace(text: snapLabel, width: compact ? 110 : 150) }
            .accessibilityLabel("Snap")
            Menu {
                Button("Import audio file…") { showImporter = true }
                Button("New MIDI region at playhead") {
                    guard let id = session.selectedChannelID, session.project.track(id)?.kind == .midi else { session.flash("SELECT A MIDI TRACK FIRST"); return }
                    session.addMidiRegion(trackID: id, atBeat: clock.transport.positionBeats)
                }
                Button("New audio track") { session.addTrack(kind: .audio) }
                Button("New MIDI track") { session.addTrack(kind: .midi) }
                if let rid = session.selectedRegionID {
                    Divider()
                    Button("Delete region", role: .destructive) {
                        if let t = session.project.tracks.first(where: { $0.region(rid) != nil }) { session.deleteRegion(rid, trackID: t.id) }
                    }
                }
            } label: {
                AltKeyFace(width: 44, height: 40) { Image(systemName: "doc.on.doc").font(.system(size: 16, weight: .semibold)) }
            }
            .accessibilityLabel("Region and file menu")
            AltIconKey(icon: "arrow.right.to.line", lit: session.followArrange, width: k, height: 40,
                       name: session.followArrange ? "Follow playhead on" : "Follow playhead off") { session.followArrange.toggle() }
            HStack(spacing: 4) {
                AltIconKey(icon: "minus.magnifyingglass", width: k, height: 40, name: "Zoom out") { zoom(by: 1 / 1.25) }
                AltIconKey(icon: "plus.magnifyingglass", width: k, height: 40, name: "Zoom in") { zoom(by: 1.25) }
            }
            Spacer(minLength: 4)
            // Snap to Scale (key and scale menu) · Map to White · Reject Out.
            ScaleSnapControls(alt: true, compact: compact)
        }
        .padding(.horizontal, compact ? 10 : 14)
        .frame(height: Self.altToolbarHeight)
    }

    private var snapLabel: String { session.arrangementSnapReadout }

    /// The Select key's glyph (both themes): a dashed square.
    private static let selectKeyIcon = "rectangle.dashed"


    private func iconKey(_ icon: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            GlyphKey(icon: icon, lit: lit, width: TracksAreaView.toolbarKeyWidth, height: TracksAreaView.toolbarHeight, iconSize: TracksAreaView.toolbarIconSize)
        }
        .buttonStyle(.plain)
    }

    /// The zoom keys: around the playhead when it is on screen, else the middle of the lanes
    /// (`ZoomKeyAnchor`), so the regions you are looking at stay where they are.
    private func zoom(by factor: Double) {
        let box = session.arrangeScroll
        let w = max(box.lanesViewWidth, 1)
        let at = ZoomKeyAnchor.x(scroll: box.beats, pointsPerBeat: box.pointsPerBeat, width: w, playhead: clock.transport.positionBeats)
        box.set(ZoomLock.once(box.map, scale: factor, at: at, width: w))
    }

    // MARK: Track headers

    private func headers(_ fit: TracksAreaFit) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                addTrackMenu {
                    Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(Hardware.textPrimary).frame(width: 28, height: 28)
                }
                .tourSpot(.addTrack)
                Button { session.leftPanel = .browser } label: { Image(systemName: "music.note.list").font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textPrimary) }.buttonStyle(.plain)
                // Find a track by name or number (UI/TrackFocusViews.swift).
                TrackSearchKey()
                // Solo off on every track; lit while anything is soloed (global Solo).
                SoloAllKey(anySolo: session.anySolo, height: fit.strip ? 22 : 26) { session.clearAllSolos() }
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: fit.strip ? CGFloat(TracksAreaFit.stripRuler) : RulerView.baseHeight)
            .background(BrushedMetal(dark: true))
            // Beside the punch ruler: Label Punch's state and menu, the same height.
            if session.project.transport.punchEnabled && !fit.strip {
                PunchRulerHeader().background(BrushedMetal(dark: true))
            }
            GeometryReader { geo in
                VStack(spacing: 2) {
                    // A collapsed stack hides its subtracks (Model/TrackStacks.swift); the
                    // numbers stay the tracks' own.
                    let allTracks = session.project.tracks
                    let shown = shownRows(viewHeight: geo.size.height)
                    ForEach(session.drawnArrangeTracks(fit)) { track in
                        Group {
                            if shown.contains(track.id) {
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
                            // A stack's subtracks drop down from under its main and slide back up
                            // into it (UI/Motion.swift); the main stays on top while they move.
                            .zIndex(track.isStackMain ? 0.5 : 0)
                            .transition(.folderDrop)
                        if session.automationView {
                            Group {
                                if shown.contains(track.id) { AutomationHeaderCell(track: track) } else { Color.clear }
                            }
                                .frame(height: automationLaneHeight)
                                .trackReorderRow(track.id, axis: .vertical, box: session.trackReorder)
                                .transition(.folderDrop)
                        }
                    }
                    // Stereo Out: the master channel as a track (added from +), for its fader,
                    // mute and master automation, like the master track.
                    if session.showMasterTrack {
                        let master = session.project.master
                        TrackHeaderRow(track: master, index: session.project.tracks.count, live: session.live(master.id))
                            .frame(height: master.laneHeight)
                        if session.automationView {
                            AutomationHeaderCell(track: master).frame(height: automationLaneHeight)
                        }
                    }
                    // Alternate theme: + Add Track under the last header (the same choices as +).
                    if ShellTheme.isAlternate {
                        addTrackMenu {
                            AltKeyFace(height: 44) {
                                HStack(spacing: 10) {
                                    Image(systemName: "plus").font(.system(size: 18, weight: .medium))
                                    Text("Add Track").font(.system(size: 17, weight: .medium))
                                }
                            }
                        }
                        .padding(.leading, 12).padding(.top, 22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                }
                // Same top-pinned layout as the lanes (see `lanes`), so a header and its clips
                // share one y however tall the area is.
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                // Moved by the scroll as one piece (only this offset follows each scroll step).
                .modifier(ArrangeShift(scroll: session.arrangeScroll, anchorBeat: nil))
                // clipped() hides what overflows but SwiftUI still hit-tests it; the content shape
                // keeps headers scrolled above the area from taking the ruler's or toolbar's taps.
                .clipped().contentShape(Rectangle()).dawMenuClip()
            }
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
                     attachmentAnchor: .rect(.rect(CGRect(origin: session.sampleDropChoice?.point ?? .zero, size: CGSize(width: 1, height: 1)))),
                     arrowEdge: .leading) { choice in
                SampleDropChoiceView(choice: choice, session: session)
                    .paletteScene()
            }
            // A MIDI file dropped on a header: Import Tempo / Match Project Tempo there.
            .background(Color.clear.midiFileDropChoice(.headers))
        }
        .background(Hardware.panel)
    }

    /// The AUv3 instruments by developer, without the ones already in the Danger Audio folder.
    private var developerFolders: [PluginCompany] {
        let stock = Set(StockCatalog.entries(.instrument, registry: session.plugins).map(\.source))
        return session.plugins.instruments
            .map { PluginCompany(name: $0.name, plugins: $0.plugins.filter { !stock.contains(.auv3($0.component)) }) }
            .filter { !$0.plugins.isEmpty }
    }

    /// + / Add Track: audio, MIDI, the master track, then instruments in developer folders.
    private func addTrackMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            Button { session.addTrack(kind: .audio) } label: { Text("Audio track"); Text(session.newAudioTrackSubtitle) }
            Button { session.addTrack(kind: .midi) } label: { Label("MIDI track (preview synth)", systemImage: "pianokeys") }
            Button { session.createDrumSequencer() } label: { Label("Step Sequencer (drum kit)", systemImage: "square.grid.4x3.fill") }
            Button { session.showMasterTrack.toggle() } label: {
                Label(session.showMasterTrack ? "Hide Stereo Out (master track)" : "Stereo Out (master track)", systemImage: "speaker.wave.2")
            }
            // Instruments in folders by developer: Danger Audio first (its categories inside:
            // Synthesizer, Sampler, Drums …), then each AUv3 developer A to Z, Other last.
            Section("Instruments") {
                Menu {
                    ForEach(StockCatalog.folders(.instrument, registry: session.plugins), id: \.key) { folder in
                        Menu {
                            ForEach(folder.items, id: \.id) { d in
                                Button { session.addInstrumentTrack(d.source) } label: { Text(d.displayName); Text(d.subtitle) }
                            }
                        } label: { Label(folder.title, systemImage: "folder") }
                    }
                } label: { Label("Danger Audio", systemImage: "folder") }
                ForEach(developerFolders) { company in
                    Menu {
                        ForEach(company.plugins) { p in
                            Button(p.component.name) { session.addInstrumentTrack(.auv3(p.component)) }
                        }
                    } label: { Label(company.name, systemImage: "folder") }
                }
            }
        } label: { label() }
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
    private func shownRows(viewHeight: CGFloat) -> Set<UUID> {
        let screen = Double(viewHeight)
        let pageTop = session.arrangeScroll.page.value.anchorY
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
    private func headerTrack(atY y: CGFloat) -> UUID? {
        var top: CGFloat = 0
        for t in session.drawnArrangeTracks() {
            let bottom = top + CGFloat(t.laneHeight)
            if y >= top && y < bottom { return t.id }
            top = bottom + 2
            if session.automationView { top += CGFloat(automationLaneHeight) + 2 }
        }
        return nil
    }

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

    private func lanes(size: CGSize, fit: TracksAreaFit) -> some View {
        // One beat ↔ x mapping for the ruler, the grid, every region and the playhead
        // (Model/Timeline.swift), so they line up at every zoom.
        // The lanes are drawn from the page's start (`anchor`) and `pageWidth` wide, and moved by
        // the rest of the scroll as one piece (ArrangeShift). The ruler, the grids and the
        // playhead are drawn on the screen with the live scroll (`ArrangeLive`).
        let page = session.arrangeScroll.page.value
        let map = page.map
        let anchor = page.anchorBeat
        let ppb = map.pointsPerBeat
        let bpb = session.beatsPerBar
        let visibleBeats = map.visibleBeats(width: size.width)
        let pageWidth = CGFloat(ArrangePage.laneWidth(screen: Double(size.width)))
        let scroll = session.arrangeScroll
        // Zoom: horizontal keeps the beat under the fingers / pointer (`anchorX`, points from the
        // lanes' left edge) under them for the whole pinch (ZoomLock: the beat is taken when the
        // pinch starts and follows the fingers), and nothing else moves the view; vertical
        // changes every lane's height.
        let zoom: (CGFloat, Bool, CGFloat) -> Void = { scale, horizontal, anchorX in
            if horizontal {
                let box = session.arrangeScroll
                box.handMoved()
                let next = box.zoomLock.step(box.map, scale: Double(scale), at: Double(anchorX), width: Double(size.width))
                box.set(next)
            } else if scale != 1 {
                session.scaleLaneHeights(by: Double(scale))   // every track evenly
            }
        }
        let zoomEnded = { session.arrangeScroll.zoomLock.end() }
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ArrangeLive(scroll: scroll) { live in
                    RulerView(map: live, beatsPerBar: bpb, width: size.width,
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
                        ArrangeLive(scroll: scroll) { live in GridView(map: live, beatsPerBar: bpb) }
                    }
                    let shown = shownRows(viewHeight: size.height)
                    VStack(spacing: 2) {
                        ForEach(session.drawnArrangeTracks(fit)) { track in
                            Group {
                                if shown.contains(track.id) {
                                    TrackLaneView(track: track, width: pageWidth, startBeat: anchor, pointsPerBeat: ppb,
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
                                // The lane a clip is dragged out of sits over the others, so the
                                // clip is seen landing on the track above or below.
                                // A stack's main stays over its subtracks while they drop down
                                // from under it or slide back up into it (UI/Motion.swift).
                                .zIndex(session.gesture.liftedLanes.contains(track.id) ? 1 : (track.isStackMain ? 0.5 : 0))
                                .transition(.folderDrop)
                            if session.automationView {
                                Group {
                                    if shown.contains(track.id) {
                                        AutomationLaneView(track: track, width: pageWidth, startBeat: anchor, pointsPerBeat: ppb, edge: session.tracksAutomationScroll)
                                    } else { Color.clear }
                                }
                                    .frame(height: automationLaneHeight)
                                    .trackReorderRow(track.id, axis: .vertical, box: session.trackReorder)
                                    .transition(.folderDrop)
                            }
                        }
                        if session.showMasterTrack {
                            let master = session.project.master
                            // The master holds no regions; its lane is the output's timeline.
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Analog.graphite.opacity(0.6))
                                // Stays at the screen's left edge while the lane moves under it.
                                Text("STEREO OUT").font(.system(size: 10, weight: .bold)).kerning(1.5)
                                    .foregroundStyle(Hardware.textSecondary).padding(.leading, 10)
                                    .modifier(ArrangePin(scroll: scroll, anchorBeat: anchor))
                            }
                            .frame(width: pageWidth, height: master.laneHeight)
                            .onTapGesture { session.select(master.id) }
                            if session.automationView {
                                AutomationLaneView(track: master, width: pageWidth, startBeat: anchor, pointsPerBeat: ppb, edge: session.tracksAutomationScroll)
                                    .frame(height: automationLaneHeight)
                            }
                        }
                        // Empty space under the last track (a drop target); a fixed height so the
                        // stack keeps its natural size (see below).
                        Rectangle().fill(Color.clear).frame(width: pageWidth).frame(height: max(120, size.height)).contentShape(Rectangle())
                            // Pointer drag here draws the drag-select box too (an empty song
                            // is all this space); a click clears the selection.
                            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(RubberBandDrag.space))
                                .onChanged { g in
                                    guard pressGate.admit(g.startLocation) else { return }
                                    guard session.activeTool(.tracks) == .pointer else { return }
                                    RubberBandDrag.changed(g, session: session, kind: .box, lane: nil)
                                }
                                .onEnded { pressStep in guard pressGate.end(pressStep.startLocation) else { return }; RubberBandDrag.ended(session) })
                            .simultaneousGesture(TapGesture().onEnded {
                                session.selectedRegionID = nil; session.tracksMarquee = nil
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
                    // Content space for the drag-select (x from the lanes' left, y from the first
                    // lane's top, unaffected by scrolling) and the box itself, drawn above the
                    // lanes only while a drag is on; it takes no touches.
                    .coordinateSpace(name: RubberBandDrag.space)
                    .overlay(alignment: .topLeading) {
                        RubberBandBox(startBeat: anchor, pointsPerBeat: ppb).allowsHitTesting(false)
                    }
                    // Pin the lanes to the top at their natural height. Without this, when the
                    // area got shorter than the tracks (a dock opening) the overflowing stack was
                    // centred, pushing every clip up off its track header (user's bug).
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // Moved by the scroll as one piece (only this offset follows each step).
                    .modifier(ArrangeShift(scroll: scroll, anchorBeat: anchor))
                    // Grid Lines in the Foreground: drawn over the regions, taking no touches
                    // (a decoration on purpose, listed in docs/STATUS.md).
                    if AppSettings.shared.gridPlacement == .foreground {
                        ArrangeLive(scroll: scroll) { live in GridView(map: live, beatsPerBar: bpb) }
                            .allowsHitTesting(false)
                    }
                    // While the cycle (or Label Punch) band is dragged, its two locators run down
                    // through the lanes as thin lines where it will land; they take no touches and go when the drag ends.
                    // The view watches only the drag box, so the lanes never redraw for it.
                    ArrangeLive(scroll: scroll) { live in LocatorLines(drag: session.loopDrag, map: live) }
                        .allowsHitTesting(false)
                }
                // A fixed size, not maxHeight: .infinity. The lanes stack above is taller than the
                // area on purpose (tracks + a screen of empty drop space); a flexible frame reports
                // that taller size, the VStack then overflowed, got centred, and pushed the ruler
                // (cycle band, bar numbers) up off the top of the screen (user's bug).
                .frame(width: size.width, height: max(0, size.height - rulerHeight(fit)), alignment: .topLeading)
                // Hit-testing too: lanes scrolled up (or the empty drop space below them) must
                // never take taps meant for the ruler, the toolbar or the docks.
                .clipped().contentShape(Rectangle()).dawMenuClip()
            }
            ArrangeLive(scroll: scroll) { live in PlayheadView(map: live, height: size.height) }
            ArrangeFollower(visibleBeats: visibleBeats)
            // Two-finger scroll and pinch zoom sit over everything but take no single touches.
            TracksGestures(
                pan: { dx, dy in
                    if abs(dx) > 2, clock.transport.playing { session.arrangeFollowPause.scrolled() }   // scrolling pauses Catch for a moment
                    if dx != 0 || dy != 0 { session.arrangeScroll.handMoved() }   // clip drags under it are scrolls
                    session.scrollBeats = BeatMap.scrollAfterPan(start: session.scrollBeats, by: Double(dx) / ppb)
                    scrollTracks(dy: dy, areaHeight: size.height, fit: fit)
                },
                pinch: zoom,
                pinchEnded: zoomEnded,
                touchHold: { p in session.showTouchToolBubble(.tracks, at: p) },
                touchPinch: { on in session.touchPinchActive = on },
                touchScroll: { on in session.touchScrollActive = on },
                optionScroll: { session.optionScrolled() })
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        // The playhead's drag reads this space (x from the lanes' left edge).
        .coordinateSpace(name: PlayheadView.space)
        .onAppear { session.arrangeScroll.lanesViewWidth = Double(size.width) }
        .onChange(of: size.width) { w in session.arrangeScroll.lanesViewWidth = Double(w) }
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
                    let anchor = min(max(session.lanePointerX ?? size.width / 2, 0), size.width)
                    // Pinch zooms time; Shift + pinch zooms time and track height together.
                    zoom(step, true, anchor)
                    if Trackpad.pinchAxes(shift: session.shiftHeld).vertical { zoom(step, false, anchor) }
                }
                .onEnded { _ in trackpadScale = nil; zoomEnded() })
        // Where the pointer is, so the ⌥ tool pie opens centred on it.
        .onContinuousHover(coordinateSpace: .global) { phase in
            if case .active(let p) = phase { session.pointerWindow = .tracks; session.pointerPoint = p }
            else { session.pointerLeft(.tracks) }
        }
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
            .onReceive(clock.position.$value) { t in
                if let to = catcher.scroll(for: t, on: session.followArrange, paused: !session.arrangeFollowPause.following(),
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
            Rectangle().fill(Hardware.rail)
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

    func body(content: Content) -> some View {
        let x: CGFloat = anchorBeat.map { a in -CGFloat(max(0, (max(0, scroll.beats) - a) * scroll.pointsPerBeat)) } ?? 0
        content.offset(x: x, y: -CGFloat(scroll.y))
    }
}

/// Keeps a label inside a moving lane at the same place on screen (the lane's name, STEREO OUT):
/// the opposite of the lane's sideways move.
struct ArrangePin: ViewModifier {
    @ObservedObject var scroll: ArrangeScroll
    let anchorBeat: Double

    func body(content: Content) -> some View {
        content.offset(x: CGFloat(max(0, (max(0, scroll.beats) - anchorBeat) * scroll.pointsPerBeat)))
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
