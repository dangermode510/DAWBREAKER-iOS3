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
// down on a region to cut it there), TEXT (rename), STRETCH (not built yet: Milestone 4).
//
// Gestures: one finger acts on a region with the current tool; two fingers scroll the area
// without moving anything; pinch horizontally to zoom the grid, vertically to change lane
// height (trackpad pinch works the same way).

struct TracksAreaView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @State private var showImporter = false
    /// The trackpad pinch's last scale, so each change applies only its own step.
    @State private var trackpadScale: CGFloat? = nil
    @State private var renameTarget: (region: UUID, track: UUID, name: String)? = nil
    @State private var renameText = ""
    @State private var showRename = false
    @State private var trackRenameText = ""
    @State private var patchNameText = ""

    private let rulerHeight: CGFloat = 36

    // Watches the scroll box as well as the session: scrolling redraws the Tracks area, not every
    // view that watches the session (Model/Session.swift, `arrangeScroll`).
    var body: some View { Watching(session.arrangeScroll) { scrolledBody } }

    @ViewBuilder private var scrolledBody: some View {
        let _ = session.structureVersion
        VStack(spacing: 0) {
            if ShellTheme.isAlternate { altToolbar } else { toolbar }
            GeometryReader { geo in
                let headerWidth = CGFloat(session.headerWidth)
                HStack(spacing: 0) {
                    headers
                        .frame(width: headerWidth)
                        // Two fingers over the track headers scroll the tracks up / down too (Logic),
                        // and a pinch one above the other sets the track height; one-finger taps
                        // and drags on the headers are untouched.
                        .overlay(TracksGestures(
                            pan: { _, dy in scrollTracks(dy: dy, areaHeight: geo.size.height) },
                            pinch: { scale, horizontal, _ in
                                guard !horizontal else { return }
                                let h = session.project.tracks.first?.laneHeight ?? 64
                                session.setLaneHeight(h * Double(scale))
                            },
                            touchPinch: { on in session.touchPinchActive = on },
                            touchScroll: { on in session.touchScrollActive = on }))
                    HeaderWidthToggle()
                    lanes(size: CGSize(width: geo.size.width - headerWidth - 8, height: geo.size.height))
                }
            }
        }
        .background(Hardware.surround)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                let target = session.selectedChannelID.flatMap { id in session.project.track(id)?.kind == .audio ? id : nil }
                session.importAudio(from: url, trackID: target, atBeat: clock.transport.positionBeats)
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
            Text((session.savePatchTracksRequest?.count ?? 0) > 1
                 ? "Saves one patch for each selected track (name – track): instrument, MIDI FX, Audio FX and console settings."
                 : "Saves this track's instrument, MIDI FX, Audio FX and console settings.")
        }
        .onChange(of: session.savePatchTracksRequest) { ids in patchNameText = ids?.first.flatMap { session.project.track($0)?.name } ?? "" }
        .alert("Region name", isPresented: $showRename) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let t = renameTarget { session.renameRegion(t.region, trackID: t.track, renameText) } }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { clock.wake() }
    }

    // MARK: Local toolbar (tool matrix)

    private var toolbar: some View {
        HStack(spacing: 8) {
            // Tracks (header density) · regions · automation (connected nodes).
            HStack(spacing: 2) {
                iconKey("list.bullet", lit: session.headerWidth >= 300) { withAnimation(.easeOut(duration: 0.15)) { session.toggleHeaderWidth() } }
                iconKey("rectangle", lit: !session.automationView) { session.automationView = false }
                iconKey("point.topleft.down.to.point.bottomright.curvepath", lit: session.automationView) { session.automationView.toggle() }
            }
            Spacer()
            // Tool matrix: select · trim · loop · scissors · stretch
            HStack(spacing: 2) {
                iconKey("rectangle.dashed", lit: session.trackTool == .pointer) { session.trackTool = .pointer }
                Button { session.trackTool = .pointer } label: {
                    GlyphKey(lit: session.trackTool == .pointer, width: 62, height: TracksAreaView.toolbarHeight) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.left.and.right.square").font(.system(size: 13, weight: .regular))
                            Text("Trim").font(.system(size: 12, weight: .medium))
                        }
                    }
                }.buttonStyle(.plain)
                iconKey("arrow.triangle.2.circlepath", lit: session.trackTool == .loop) { session.trackTool = .loop }
                iconKey("scissors", lit: session.trackTool == .split) { session.trackTool = .split }
                iconKey("arrow.left.and.right", lit: session.trackTool == .stretch) { session.trackTool = session.trackTool == .stretch ? .pointer : .stretch }
            }
            iconKey("textformat", lit: session.trackTool == .text) { session.trackTool = .text }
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
                GlyphKey(icon: "doc.on.doc", lit: false, width: 34, height: TracksAreaView.toolbarHeight, iconSize: 13)
            }
            Spacer()
            // Snap
            Menu {
                SnapMenuItems(selection: $session.arrangeSnap, includeMain: false) { v in
                    v.readout(beatsPerBar: session.beatsPerBar, lineBeats: session.arrangementLineBeats)
                }
            } label: {
                // Line (the default) reads out what the zoom has made it, live while you pinch
                // or spread on the trackpad: Bar, 1/2, 1/4, 1/8, 1/16 … (Logic's Smart snap).
                // Fixed width so the readout changing never shifts the keys beside it.
                VStack(spacing: 0) {
                    Text("Snap").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                    HStack(spacing: 3) {
                        Text(snapLabel).font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                    }
                }
                .frame(width: 92)
            }
            // Follow Playhead (Catch): the Tracks area pages with the playhead while playing.
            iconKey("arrow.right.to.line", lit: session.followArrange) { session.followArrange.toggle() }
                .accessibilityLabel(session.followArrange ? "Follow playhead on" : "Follow playhead off")
            iconKey("ellipsis", lit: false) { session.flash("MORE — ZOOM: PINCH THE LANES; − / + KEYS: CMD − / CMD =") }
        }
        .padding(.horizontal, 10)
        .frame(height: TracksAreaView.toolbarHeight)
        .background(BrushedMetal(dark: true))
    }

    /// Slim edit bar (was 44 pt); its keys are bare glyphs, each the full bar height to touch.
    static let toolbarHeight: CGFloat = 32

    // MARK: Alternate toolbar (UI/ShellTheme.swift)

    /// Tracks · header size, regions, automation · Pointer, Pencil, Trim, Loop, Scissors, Stretch,
    /// Text · Snap · the file menu · Follow · zoom · key. Every key of the Classic toolbar is here
    /// (Tyrone, 2026-11-04: "if a button we have in our current version isnt on the alternate
    /// version add it"). When the window is too narrow for the row it scrolls sideways.
    private var altToolbar: some View {
        ViewThatFits(in: .horizontal) {
            altToolbarRow(compact: false)
            altToolbarRow(compact: true)
            ScrollView(.horizontal, showsIndicators: false) { altToolbarRow(compact: true) }
        }
        .frame(height: 60)
        .background(Hardware.surround)
    }

    private func altToolbarRow(compact: Bool) -> some View {
        let k: CGFloat = compact ? 40 : 48
        return HStack(spacing: compact ? 6 : 10) {
            AltWindowTitle(title: "Tracks", icon: "square.3.layers.3d")
                .frame(width: compact ? 110 : min(200, max(130, CGFloat(session.headerWidth) - 60)), alignment: .leading)
            AltRule()
            HStack(spacing: 4) {
                AltIconKey(icon: "list.bullet", lit: session.headerWidth >= 300, width: k, height: 40, name: "Wide track headers") {
                    withAnimation(.easeOut(duration: 0.15)) { session.toggleHeaderWidth() }
                }
                AltIconKey(icon: "rectangle", lit: !session.automationView, width: k, height: 40, name: "Regions") { session.automationView = false }
                AltIconKey(icon: "point.topleft.down.to.point.bottomright.curvepath", lit: session.automationView, width: k, height: 40, name: "Automation") { session.automationView.toggle() }
            }
            AltRule()
            HStack(spacing: 4) {
                AltIconKey(icon: "cursorarrow", lit: session.tracksTool == .pointer && session.trackTool == .pointer, width: k, height: 40, name: "Pointer") {
                    session.trackTool = .pointer; session.setTool(.pointer, window: .tracks)
                }
                AltIconKey(icon: "pencil", lit: session.tracksTool == .pencil, width: k, height: 40, name: "Pencil") { session.setTool(.pencil, window: .tracks) }
                AltIconKey(icon: "arrow.left.and.right.square", lit: session.trackTool == .pointer && session.tracksTool == .pointer, width: k, height: 40, name: "Trim") { session.trackTool = .pointer }
                AltIconKey(icon: "arrow.triangle.2.circlepath", lit: session.trackTool == .loop, width: k, height: 40, name: "Loop") { session.trackTool = .loop }
                AltIconKey(icon: "scissors", lit: session.trackTool == .split, width: k, height: 40, name: "Scissors") { session.trackTool = .split }
                AltIconKey(icon: "arrow.left.and.right", lit: session.trackTool == .stretch, width: k, height: 40, name: "Stretch") { session.trackTool = session.trackTool == .stretch ? .pointer : .stretch }
                AltIconKey(icon: "textformat", lit: session.trackTool == .text, width: k, height: 40, name: "Text") { session.trackTool = .text }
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
            AltKeyMenu(face: true, width: compact ? 130 : 170)
        }
        .padding(.horizontal, compact ? 10 : 14)
        .frame(height: 60)
    }

    private var snapLabel: String { session.arrangementSnapReadout }

    private func iconKey(_ icon: String, lit: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            GlyphKey(icon: icon, lit: lit, width: 34, height: TracksAreaView.toolbarHeight, iconSize: 13)
        }
        .buttonStyle(.plain)
    }

    private func zoom(by factor: Double) {
        session.pointsPerBeat = min(max(session.pointsPerBeat * factor, 2), 2000)
    }

    // MARK: Track headers

    private var headers: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                addTrackMenu {
                    Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(Hardware.textPrimary).frame(width: 28, height: 28)
                }
                Button { session.leftPanel = .browser } label: { Image(systemName: "music.note.list").font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textPrimary) }.buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: rulerHeight)
            .background(BrushedMetal(dark: true))
            GeometryReader { geo in
                VStack(spacing: 2) {
                    // A collapsed stack hides its subtracks (Model/TrackStacks.swift); the
                    // numbers stay the tracks' own, like Logic.
                    let allTracks = session.project.tracks
                    ForEach(session.project.arrangeTracks) { track in
                        TrackHeaderRow(track: track, index: allTracks.firstIndex { $0.id == track.id } ?? 0, live: session.live(track.id))
                            .frame(height: track.laneHeight)
                        if session.automationView {
                            AutomationHeaderCell(track: track).frame(height: automationLaneHeight)
                        }
                    }
                    // Stereo Out: the master channel as a track (added from +), for its fader,
                    // mute and master automation, like Logic's master track.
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
                .offset(y: -session.scrollY)
                // clipped() hides what overflows but SwiftUI still hit-tests it; the content shape
                // keeps headers scrolled above the area from taking the ruler's or toolbar's taps.
                .clipped().contentShape(Rectangle()).dawMenuClip()
            }
            // Library drops on the headers (Model/HeaderDrop.swift): a sound asks Sample to
            // Keyboard / Add to BreakBoss / Cancel at the drop point; an instrument makes a new track.
            .onDrop(of: DragPayload.types, isTargeted: nil) { providers, location in
                let id = headerTrack(atY: location.y + CGFloat(session.scrollY))
                return DragPayload.load(from: providers) { payload in
                    session.headerDrop(payload, onTrack: id, at: location)
                }
            }
            .popover(item: Binding(get: { session.sampleDropChoice }, set: { session.sampleDropChoice = $0 }),
                     attachmentAnchor: .rect(.rect(CGRect(origin: session.sampleDropChoice?.point ?? .zero, size: CGSize(width: 1, height: 1)))),
                     arrowEdge: .leading) { choice in
                SampleDropChoiceView(choice: choice, session: session)
                    .paletteScene()
            }
        }
        .background(Hardware.panel)
    }

    /// + / Add Track: audio, MIDI, the master track, stock and AUv3 instruments.
    private func addTrackMenu<L: View>(@ViewBuilder label: () -> L) -> some View {
        Menu {
            Button { session.addTrack(kind: .audio) } label: { Label("Audio track", systemImage: "waveform") }
            Button { session.addTrack(kind: .midi) } label: { Label("MIDI track (preview synth)", systemImage: "pianokeys") }
            Button { session.showMasterTrack.toggle() } label: {
                Label(session.showMasterTrack ? "Hide Stereo Out (master track)" : "Stereo Out (master track)", systemImage: "speaker.wave.2")
            }
            Section("Stock instruments") {
                ForEach(StockCatalog.all.filter { $0.kind == .instrument }, id: \.typeID) { d in
                    Button(d.displayName) { session.addInstrumentTrack(.internalModule(typeID: d.typeID)) }
                }
            }
            ForEach(session.plugins.instruments) { company in
                Section(company.name) {
                    ForEach(company.plugins) { p in
                        Button(p.component.name) { session.addInstrumentTrack(.auv3(p.component)) }
                    }
                }
            }
        } label: { label() }
    }

    /// The track whose header is at `y` (points from the top of the first header, scrolling
    /// included); nil below the last track.
    private func headerTrack(atY y: CGFloat) -> UUID? {
        var top: CGFloat = 0
        for t in session.project.arrangeTracks {
            let bottom = top + CGFloat(t.laneHeight)
            if y >= top && y < bottom { return t.id }
            top = bottom + 2
            if session.automationView { top += CGFloat(automationLaneHeight) + 2 }
        }
        return nil
    }

    /// Up / down through the tracks (lanes and headers scroll together), never past the last one.
    private func scrollTracks(dy: CGFloat, areaHeight: CGFloat) {
        let extra = session.automationView ? automationLaneHeight + 2 : 0
        let maxY = max(0, session.project.arrangeTracks.reduce(0) { $0 + $1.laneHeight + 2 + extra } - Double(areaHeight - rulerHeight) + 40)
        session.scrollY = min(max(0, session.scrollY - Double(dy)), maxY)
    }

    // MARK: Ruler and lanes

    private func lanes(size: CGSize) -> some View {
        let ppb = session.pointsPerBeat
        let bpb = session.beatsPerBar
        let visibleBeats = Double(size.width) / ppb
        // Zoom: horizontal keeps the beat under `anchorX` (points from the lanes' left edge)
        // where it is; vertical changes every lane's height.
        let zoom: (CGFloat, Bool, CGFloat) -> Void = { scale, horizontal, anchorX in
            if horizontal {
                let beforeScroll = session.scrollBeats, beforeVisible = Double(size.width) / session.pointsPerBeat
                let beatAtAnchor = session.scrollBeats + Double(anchorX) / session.pointsPerBeat
                session.pointsPerBeat = min(max(session.pointsPerBeat * Double(scale), 2), 2000)
                let anchored = max(0, beatAtAnchor - Double(anchorX) / session.pointsPerBeat)
                // The playhead stays on screen through the zoom (Tyrone: it must never vanish).
                session.scrollBeats = PlayheadKeep.scroll(anchored, visibleBeats: Double(size.width) / session.pointsPerBeat,
                                                          playhead: clock.transport.positionBeats,
                                                          beforeScroll: beforeScroll, beforeVisibleBeats: beforeVisible)
            } else {
                let h = session.project.tracks.first?.laneHeight ?? 64
                session.setLaneHeight(h * Double(scale))
            }
        }
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                RulerView(startBeat: session.scrollBeats, visibleBeats: visibleBeats, beatsPerBar: bpb, width: size.width,
                          loop: session.project.transport, height: rulerHeight) { beat in
                    session.locate(beats: beat)
                }
                ZStack(alignment: .topLeading) {
                    // Settings › App › View › Grid Lines › Placement: Background (behind the
                    // regions, here) or Foreground (over them, below).
                    if AppSettings.shared.gridPlacement == .background {
                        GridView(startBeat: session.scrollBeats, visibleBeats: visibleBeats, beatsPerBar: bpb, pointsPerBeat: ppb)
                    }
                    VStack(spacing: 2) {
                        ForEach(session.project.arrangeTracks) { track in
                            TrackLaneView(track: track, width: size.width, startBeat: session.scrollBeats, pointsPerBeat: ppb,
                                     onRename: { region in
                                         renameTarget = (region.id, track.id, region.name)
                                         renameText = region.name
                                         showRename = true
                                     })
                                .frame(height: track.laneHeight)
                            if session.automationView {
                                AutomationLaneView(track: track, width: size.width, startBeat: session.scrollBeats, pointsPerBeat: ppb)
                                    .frame(height: automationLaneHeight)
                            }
                        }
                        if session.showMasterTrack {
                            let master = session.project.master
                            // The master holds no regions; its lane is the output's timeline.
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Analog.graphite.opacity(0.6))
                                Text("STEREO OUT").font(.system(size: 10, weight: .bold)).kerning(1.5)
                                    .foregroundStyle(Hardware.textSecondary).padding(.leading, 10)
                            }
                            .frame(height: master.laneHeight)
                            .onTapGesture { session.select(master.id) }
                            if session.automationView {
                                AutomationLaneView(track: master, width: size.width, startBeat: session.scrollBeats, pointsPerBeat: ppb)
                                    .frame(height: automationLaneHeight)
                            }
                        }
                        // Empty space under the last track (a drop target); a fixed height so the
                        // stack keeps its natural size (see below).
                        Rectangle().fill(Color.clear).frame(maxWidth: .infinity).frame(height: max(120, size.height)).contentShape(Rectangle())
                            // Pointer drag here draws the drag-select box too (an empty song
                            // is all this space); a click clears the selection.
                            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(RubberBandDrag.space))
                                .onChanged { g in
                                    guard session.activeTool(.tracks) == .pointer else { return }
                                    RubberBandDrag.changed(g, session: session, startBeat: session.scrollBeats, pointsPerBeat: ppb)
                                }
                                .onEnded { _ in RubberBandDrag.ended(session) })
                            .simultaneousGesture(TapGesture().onEnded {
                                session.selectedRegionID = nil; session.tracksMarquee = nil
                            })
                            .onContinuousHover { phase in
                                if case .active(let p) = phase { session.arrangeMenuBeat = session.scrollBeats + Double(p.x) / ppb }
                            }
                            .dawContextMenu { ArrangementMenu(trackID: nil) }
                            .onDrop(of: [.text, .plainText], isTargeted: nil) { providers, location in
                                DragPayload.load(from: providers) { payload in
                                    session.drop(payload, onTrack: nil, atBeat: session.snapBeat(session.scrollBeats + Double(location.x) / ppb))
                                }
                            }
                    }
                    // Grid Lines in the Foreground: drawn over the regions, taking no touches
                    // (a decoration on purpose, listed in docs/STATUS.md).
                    .overlay(alignment: .topLeading) {
                        if AppSettings.shared.gridPlacement == .foreground {
                            GridView(startBeat: session.scrollBeats, visibleBeats: visibleBeats, beatsPerBar: bpb, pointsPerBeat: ppb)
                                .allowsHitTesting(false)
                        }
                    }
                    // Content space for the drag-select (x from the lanes' left, y from the first
                    // lane's top, unaffected by scrolling) and the box itself, drawn above the
                    // lanes only while a drag is on; it takes no touches.
                    .coordinateSpace(name: RubberBandDrag.space)
                    .overlay(alignment: .topLeading) {
                        RubberBandBox(startBeat: session.scrollBeats, pointsPerBeat: ppb).allowsHitTesting(false)
                    }
                    // Pin the lanes to the top at their natural height. Without this, when the
                    // area got shorter than the tracks (a dock opening) the overflowing stack was
                    // centred, pushing every clip up off its track header (user's bug).
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .offset(y: -session.scrollY)
                }
                // A fixed size, not maxHeight: .infinity. The lanes stack above is taller than the
                // area on purpose (tracks + a screen of empty drop space); a flexible frame reports
                // that taller size, the VStack then overflowed, got centred, and pushed the ruler
                // (cycle band, bar numbers) up off the top of the screen (user's bug).
                .frame(width: size.width, height: max(0, size.height - rulerHeight), alignment: .topLeading)
                // Hit-testing too: lanes scrolled up (or the empty drop space below them) must
                // never take taps meant for the ruler, the toolbar or the docks.
                .clipped().contentShape(Rectangle()).dawMenuClip()
            }
            PlayheadView(startBeat: session.scrollBeats, pointsPerBeat: ppb, height: size.height)
            ArrangeFollower(visibleBeats: visibleBeats)
            // Two-finger scroll and pinch zoom sit over everything but take no single touches.
            TracksGestures(
                pan: { dx, dy in
                    if abs(dx) > 2, clock.transport.playing { session.arrangeFollowPause.scrolled() }   // scrolling pauses Catch for a moment
                    session.scrollBeats = max(0, session.scrollBeats - Double(dx) / ppb)
                    scrollTracks(dy: dy, areaHeight: size.height)
                },
                pinch: zoom,
                touchHold: { p in session.showTouchToolBubble(.tracks, at: p) },
                touchPinch: { on in session.touchPinchActive = on },
                touchScroll: { on in session.touchScrollActive = on },
                commandScroll: { session.commandScrolled() })
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        // Trackpad / touchpad pinch: spread to zoom in, pinch to zoom out, around the pointer
        // (Shift: track height too). Touch-screen pinches stay with TracksGestures, which reads the
        // finger angle; this one skips while a touch pinch is running so they never double up.
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { value in
                    guard !session.touchPinchActive else { trackpadScale = nil; return }
                    let last = trackpadScale ?? 1
                    trackpadScale = value
                    let step = value / max(last, 0.0001)
                    let anchor = min(max(session.lanePointerX ?? size.width / 2, 0), size.width)
                    // Pinch zooms time; Shift + pinch zooms time and track height together.
                    zoom(step, true, anchor)
                    if Trackpad.pinchAxes(shift: session.shiftHeld).vertical { zoom(step, false, anchor) }
                }
                .onEnded { _ in trackpadScale = nil })
        // Where the pointer is, so the ⌘ tool pie opens centred on it.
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

// MARK: - Track header

private struct TrackHeaderRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let index: Int
    @ObservedObject var live: ChannelLive
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    /// Expanded (≥ 300 pt) is the platinum channel header; narrower is the compact header.
    private var expanded: Bool { session.headerWidth >= 300 }

    var body: some View {
        let selected = session.isTrackSelected(track.id)
        HStack(spacing: 0) {
            // Inside a stack: a bracket in each stack's colour, outermost first (Logic's indent).
            ForEach(Array(stackBrackets.enumerated()), id: \.offset) { _, color in
                Rectangle().fill(color.color).frame(width: 6)
                    .overlay(alignment: .trailing) { Rectangle().fill(Color.black.opacity(0.35)).frame(width: 1) }
            }
            // Number column in the track colour.
            ZStack(alignment: .topLeading) {
                track.color.color
                Text("\(index + 1)").font(.system(size: 18, weight: .medium)).foregroundStyle(Hardware.textPrimary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: expanded && !ShellTheme.isAlternate ? 46 : 0)
            .clipped()
            if ShellTheme.isAlternate { altBody(selected: selected) } else if expanded { expandedBody } else { compactBody }
        }
        .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(selected && !ShellTheme.isAlternate ? Hardware.accent : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
        // Tap: this track; Shift-tap: a range of tracks, or a selected one out (TrackSelection).
        .onTapGesture { session.tapTrackHeader(track.id) }
        // Right-click, two-finger click / tap, or touch-and-hold: Logic's track menu, on every
        // selected track.
        .dawContextMenu { TrackMenu(track: track) }
    }

    // MARK: Expanded: name, M S R, input, horizontal fader with scale, pan, meter, RACK n/8

    private var expandedBody: some View {
        ZStack(alignment: .leading) {
            DAWPlatinumPlate(corner: 0)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: trackIcon).font(.system(size: 13, weight: .bold)).foregroundStyle(track.color.color)
                        Text(live.name).font(.system(size: 15, weight: .bold)).foregroundStyle(Analog.engraving).lineLimit(1)
                    }
                    HStack(spacing: 4) {
                        if session.headerButtons.contains(.mute) { key("M", live.mute, Analog.audioBlue) { session.setMute(track.id, !live.mute) } }
                        if session.headerButtons.contains(.solo) { key("S", live.solo, Analog.vocalAmber) { session.setSolo(track.id, !live.solo) } }
                        if track.kind == .audio && session.headerButtons.contains(.input) {
                            key("I", live.monitor == .on, Analog.vocalAmber) { session.setMonitor(track.id, live.monitor == .on ? .auto : .on) }
                        }
                        if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.freeze) {
                            freezeKey(w: 32, h: 28)
                        }
                        if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.record) {
                            Button { session.select(track.id); session.toggleRecord() } label: {
                                IlluminatedKey(title: "R", lit: live.armed || (track.kind == .midi && session.recordArmed && session.selectedChannelID == track.id),
                                               litColor: Analog.recordRed, width: 32, height: 28)
                                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Analog.recordRed.opacity(0.8), lineWidth: 1.5))
                            }.buttonStyle(.plain)
                        }
                        if track.stackKind == .summing && session.headerButtons.contains(.record) { stackArmKey(w: 32, h: 28) }
                    }
                    if track.kind == .audio {
                        Menu {
                            Button("Input monitoring \(live.monitor == .on ? "off" : "on")") { session.setMonitor(track.id, live.monitor == .on ? .auto : .on) }
                        } label: {
                            HStack { Text("IN \(index + 1)").font(.system(size: 11, weight: .semibold)); Spacer(); Image(systemName: "arrowtriangle.down.fill").font(.system(size: 7)) }
                                .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 8).frame(width: 104, height: 22)
                                .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panel))
                        }
                    } else if let kind = track.stackKind {
                        Text(kind.title.uppercased()).font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                            .padding(.horizontal, 8).frame(width: 104, height: 22, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panel))
                    } else {
                        Text(live.instrumentName ?? "NO INSTRUMENT").font(.system(size: 9, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                            .padding(.horizontal, 8).frame(width: 104, height: 22, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panel))
                    }
                }
                .frame(width: 110, alignment: .leading)
                // Horizontal fader with scale
                VStack(spacing: 2) {
                    HStack { Text("-∞"); Spacer(); Text("-12"); Spacer(); Text("0"); Spacer(); Text("+12") }
                        .font(.system(size: 8, weight: .medium)).foregroundStyle(Analog.engraving)
                    HorizontalFader(decibels: Binding(get: { live.faderDecibels }, set: { session.setFader(track.id, decibels: $0) }),
                                    onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
                        .frame(height: 30)
                }
                .frame(minWidth: 90, maxWidth: 150)
                // Pan knob in the track colour
                VStack(spacing: 0) {
                    PanValueText(pan: live.pan, size: 8)
                    ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(track.id, $0 * 2 - 1) }),
                              color: panColor, size: 34, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                              name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
                    HStack { Text("L"); Spacer(); Text("R") }.font(.system(size: 7)).foregroundStyle(Analog.engraving).frame(width: 40)
                }
                HeaderMeter(meter: clock.meter(track.id)).frame(width: 16).padding(.vertical, 8)
                if track.canHostPlugins { rackKey } else {
                    // A Folder Stack's main hosts no plug-ins: the key's space stays, so every
                    // header's controls line up.
                    Color.clear.frame(width: 56, height: 50)
                }
                if track.isStackMain { stackChevron }
            }
            .padding(.horizontal, 12)
            // The name and every key stay pinned to the left edge whatever the width (user's call).
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipped().contentShape(Rectangle())
    }

    /// RACK n/8: opens the track's rack in the Plug-ins dock.
    private var rackKey: some View {
        Button { session.openRack(track.id, section: .audioEffect) } label: {
            VStack(spacing: 2) {
                Text("RACK").font(.system(size: 10, weight: .bold))
                Text("\(live.rackCount)/\(Rack.slotCount)").font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(Hardware.textPrimary).frame(width: 56, height: 50)
            .background(RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Hardware.panel, Hardware.surround], startPoint: .top, endPoint: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.black))
        }.buttonStyle(.plain).accessibilityLabel("Rack, audio effects \(live.rackCount) of 8")
    }

    // MARK: Alternate (UI/ShellTheme.swift): icon, name, M S R, volume, pan, FX

    private func altBody(selected: Bool) -> some View {
        let wide = session.headerWidth >= 300
        return HStack(spacing: 8) {
            // The selected track: an accent bar on the leading edge and a lifted row.
            Rectangle().fill(selected ? Hardware.accent : Color.clear).frame(width: 4)
            Image(systemName: AltTrackIcon.name(track)).font(.system(size: 20, weight: .regular))
                .foregroundStyle(Hardware.textPrimary).frame(width: 30)
            Text(live.name).font(.system(size: 17, weight: .medium)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: wide ? 120 : .infinity, alignment: .leading)
            HStack(spacing: 4) {
                if session.headerButtons.contains(.mute) { altKey("M", on: live.mute, color: Analog.audioBlue, name: "Mute") { session.setMute(track.id, !live.mute) } }
                if session.headerButtons.contains(.solo) { altKey("S", on: live.solo, color: Analog.vocalAmber, name: "Solo") { session.setSolo(track.id, !live.solo) } }
                if track.kind == .audio && session.headerButtons.contains(.input) {
                    altKey("I", on: live.monitor == .on, color: Analog.vocalAmber, name: "Input monitoring") { session.setMonitor(track.id, live.monitor == .on ? .auto : .on) }
                }
                if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.record) {
                    altKey("R", on: live.armed || (track.kind == .midi && session.recordArmed && session.selectedChannelID == track.id), color: Analog.recordRed, name: "Record arm") {
                        session.select(track.id); session.toggleRecord()
                    }
                }
                if track.stackKind == .summing && session.headerButtons.contains(.record) {
                    altKey("R", on: session.stackArmed(track.id), color: Analog.recordRed, name: "Arm every track in \(track.name)") { session.toggleStackArm(track.id) }
                }
                if (track.kind == .audio || track.kind == .midi) && session.headerButtons.contains(.freeze) {
                    altKey("❄", on: track.frozenClipID != nil, color: Analog.audioBlue, name: track.frozenClipID != nil ? "Unfreeze" : "Freeze") { session.toggleFreeze(track.id) }
                }
            }
            if wide {
                // Volume: the same fader law as every fader; green up to the level.
                AltHSlider(value: LongFader.position(forDecibels: live.faderDecibels),
                           onChange: { session.setFader(track.id, decibels: LongFader.decibels(forPosition: $0)) },
                           defaultValue: LongFader.position(forDecibels: 0), thumb: 16, name: "Volume",
                           valueText: { p in let d = LongFader.decibels(forPosition: p); return d <= -119 ? "minus infinity" : String(format: "%.1f dB", d) },
                           onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Volume") })
                    .frame(width: 80)
                ColorKnob(value: Binding(get: { (live.pan + 1) / 2 }, set: { session.setPan(track.id, $0 * 2 - 1) }),
                          color: Hardware.control, size: 28, onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Pan") },
                          name: "Pan", format: { PanReadout.text($0 * 2 - 1) })
                if track.canHostPlugins {
                    Button { session.openRack(track.id, section: .audioEffect) } label: {
                        AltKeyFace(lit: session.openRackChannelID == track.id, width: 40, height: 30, corner: 6) {
                            Text("FX").font(.system(size: 13, weight: .semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("FX rack, \(live.rackCount) of 8")
                }
            }
            if track.isStackMain { stackChevron }
            Spacer(minLength: 0)
        }
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(selected ? Hardware.control.opacity(0.55) : Hardware.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
        .clipped().contentShape(Rectangle())
    }

    private func altKey(_ t: String, on: Bool, color: Color, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? Color.white : Hardware.textPrimary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(on ? color : Hardware.control))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Hardware.seam, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(on ? "On" : "Off")
    }

    // MARK: Track stacks (Model/TrackStacks.swift)

    /// The colours of the stacks this track sits in, outermost first.
    private var stackBrackets: [TrackColor] {
        let p = session.project
        return p.stackAncestorIDs(of: track.id).reversed().compactMap { id in p.tracks.first { $0.id == id }?.color }
    }

    /// The chevron on a stack's main: collapse / expand its subtracks.
    private var stackChevron: some View {
        Button { session.toggleStackCollapsed(track.id) } label: {
            Image(systemName: track.stackCollapsed ? "chevron.right" : "chevron.down")
                .font(.system(size: 14, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.panel))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(track.stackCollapsed ? "Expand \(track.name)" : "Collapse \(track.name)")
    }

    /// R on a Summing Stack's main: arms every subtrack.
    private func stackArmKey(w: CGFloat, h: CGFloat) -> some View {
        Button { session.toggleStackArm(track.id) } label: {
            IlluminatedKey(title: "R", lit: session.stackArmed(track.id), litColor: Analog.recordRed, width: w, height: h)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Analog.recordRed.opacity(0.8), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Arm every track in \(track.name)")
    }

    // MARK: Compact: number box, name, type well, M S R, meter

    private var compactBody: some View {
        ZStack(alignment: .leading) {
            DAWPlatinumPlate(corner: 0)
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("\(index + 1)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                            .frame(width: 24, height: 22).background(RoundedRectangle(cornerRadius: 3).fill(Hardware.panel))
                        Text(live.name).font(.system(size: 14, weight: .bold)).foregroundStyle(Analog.engraving).lineLimit(1)
                    }
                    HStack(spacing: 3) {
                        // Type well: waveform for audio, notes for MIDI, in the track colour.
                        Image(systemName: trackIcon).font(.system(size: 12, weight: .bold))
                            .foregroundStyle(track.color.color).frame(width: 34, height: 26)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Hardware.surround))
                        if session.headerWidth >= 150 {
                            if session.headerButtons.contains(.mute) { key("M", live.mute, Analog.audioBlue, w: 24, h: 24) { session.setMute(track.id, !live.mute) } }
                            if session.headerButtons.contains(.solo) { key("S", live.solo, Analog.vocalAmber, w: 24, h: 24) { session.setSolo(track.id, !live.solo) } }
                            if track.kind == .audio && session.headerButtons.contains(.input) {
                                key("I", live.monitor == .on, Analog.vocalAmber, w: 24, h: 24) { session.setMonitor(track.id, live.monitor == .on ? .auto : .on) }
                            }
                            if track.kind != .bus && session.headerButtons.contains(.freeze) { freezeKey(w: 24, h: 24) }
                            if track.kind != .bus && session.headerButtons.contains(.record) {
                                Button { session.select(track.id); session.toggleRecord() } label: {
                                    IlluminatedKey(title: "R", lit: live.armed, litColor: Analog.recordRed, width: 24, height: 24, dark: false)
                                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Analog.recordRed.opacity(0.7), lineWidth: 1))
                                }.buttonStyle(.plain)
                            }
                            if track.stackKind == .summing && session.headerButtons.contains(.record) { stackArmKey(w: 24, h: 24) }
                        }
                    }
                }
                Spacer(minLength: 0)
                if track.isStackMain { stackChevron }
                if session.headerWidth >= 170 { HeaderMeter(meter: clock.meter(track.id)).frame(width: 18).padding(.vertical, 6) }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipped().contentShape(Rectangle())
    }

    /// Change Icon: the track's own icon, else waveform (audio) / keys (MIDI).
    private var trackIcon: String { track.icon ?? (track.stackKind == .folder ? "folder" : track.stackKind == .summing ? "sum" : track.kind == .midi ? "pianokeys" : "waveform") }

    /// Freeze (❄): lit while the track plays its render.
    private func freezeKey(w: CGFloat, h: CGFloat) -> some View {
        Button { session.toggleFreeze(track.id) } label: {
            IlluminatedKey(title: "❄", lit: track.frozenClipID != nil, litColor: Analog.audioBlue, width: w, height: h)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(track.frozenClipID != nil ? "Unfreeze \(track.name)" : "Freeze \(track.name)")
    }

    private var panColor: Color {
        switch track.color {
        case .green, .teal: return Analog.midiGreen
        case .amber, .orange: return Analog.lf
        default: return Analog.hf
        }
    }

    private func key(_ t: String, _ on: Bool, _ c: Color, w: CGFloat = 32, h: CGFloat = 28, action: @escaping () -> Void) -> some View {
        Button(action: action) { IlluminatedKey(title: t, lit: on, litColor: c, width: w, height: h) }.buttonStyle(.plain)
    }
}

/// The header's stereo LED meter, from the channel's real telemetry.
private struct HeaderMeter: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var meter: ChannelMeter
    var body: some View {
        HStack(spacing: 1) {
            LEDBar(decibels: meter.leftDecibels, segments: 10, width: 4)
            LEDBar(decibels: meter.rightDecibels, segments: 10, width: 4)
        }
    }
}

/// Horizontal ivory-cap fader on a recessed slot (track headers).
private struct HorizontalFader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var decibels: Double
    var onBegin: () -> Void = {}
    var onEnd: () -> Void = {}
    @State private var start: Double? = nil
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let capW: CGFloat = 26
            let pos = CGFloat(LongFader.position(forDecibels: decibels))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black).frame(height: 7).padding(.horizontal, capW / 2)
                IvoryCap(width: capW, height: 30, horizontal: true).offset(x: (w - capW) * pos)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { g in
                    if start == nil { start = LongFader.position(forDecibels: decibels); onBegin() }
                    decibels = LongFader.decibels(forPosition: min(1, max(0, (start ?? 0) + Double(g.translation.width / max(w - capW, 1)))))
                }
                .onEnded { _ in start = nil; onEnd() })
            .onTapGesture(count: 2) { onBegin(); decibels = 0; onEnd() }
        }
    }
}

/// How many bars apart the ruler numbers its bars: the smallest power of two that keeps the
/// numbers at least 44 points apart.
enum RulerBars {
    static func step(pointsPerBar: Double) -> Int {
        var step = 1
        while Double(step) * pointsPerBar < 44 && step < 1 << 20 { step *= 2 }
        return step
    }
}

private struct RulerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let startBeat: Double
    let visibleBeats: Double
    let beatsPerBar: Double
    let width: CGFloat
    let loop: TransportState
    let height: CGFloat
    let locate: (Double) -> Void
    @EnvironmentObject var session: Session
    private enum CycleDrag { case none, left, right, body(offset: Double) }
    @State private var cycleDrag: CycleDrag = .none

    var body: some View {
        let ppb = width / CGFloat(max(visibleBeats, 0.001))
        let cycleH = height * 0.5
        let x0 = CGFloat(loop.loopStartBeats - startBeat) * ppb
        let x1 = CGFloat(loop.loopEndBeats - startBeat) * ppb
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Hardware.rail)
            // Ticks at the zoom's grid (the same lines the lanes draw and Line snap uses):
            // beats taller, finer divisions short, so the ruler subdivides as you zoom in.
            let lineStep = ZoomGrid.lineBeats(pointsPerBeat: Double(ppb), beatsPerBar: beatsPerBar)
            if lineStep < beatsPerBar {
                Canvas { context, size in
                    var b = (startBeat / lineStep).rounded(.down) * lineStep
                    let end = startBeat + visibleBeats
                    while b <= end {
                        let onBar = abs(b / beatsPerBar - (b / beatsPerBar).rounded()) < 1e-6
                        if !onBar {
                            let onBeat = abs(b - b.rounded()) < 1e-6
                            let x = CGFloat(b - startBeat) * ppb
                            let h: CGFloat = onBeat ? 7 : 4
                            context.fill(Path(CGRect(x: x, y: size.height - h, width: 1, height: h)),
                                         with: .color(Hardware.textSecondary.opacity(onBeat ? 0.45 : 0.3)))
                        }
                        b += lineStep
                    }
                }
                .frame(width: width, height: height)
                .allowsHitTesting(false)
            }
            // Bar numbers and lines in the lower half, every 1, 2, 4, 8, 16… bars (Logic's
            // steps when zoomed out: 1, 17, 33…), counted from bar 1 so they never jump as
            // the area scrolls.
            let barStep = RulerBars.step(pointsPerBar: Double(ppb) * beatsPerBar)
            let firstBar = Int(floor(startBeat / beatsPerBar)) / barStep * barStep
            let lastBar = Int(ceil((startBeat + visibleBeats) / beatsPerBar))
            ForEach(Array(stride(from: firstBar, through: lastBar, by: barStep)), id: \.self) { bar in
                let x = CGFloat(Double(bar) * beatsPerBar - startBeat) * ppb
                Text("\(bar + 1)").font(.system(size: 11, weight: .medium)).foregroundStyle(Hardware.textPrimary).offset(x: x + 4, y: cycleH + 2)
                Rectangle().fill(Hardware.textSecondary).frame(width: 1, height: height - cycleH).offset(x: x, y: cycleH)
            }
            // Cycle bar (Logic's yellow band): drag the body to move, the ends to resize.
            RoundedRectangle(cornerRadius: 3)
                .fill(loop.loopEnabled ? Hardware.capAmber : Hardware.capAmber.opacity(0.28))
                .frame(width: max(8, x1 - x0), height: cycleH - 4)
                .offset(x: x0, y: 2)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.black.opacity(0.25)).frame(width: 10)
                        Spacer(minLength: 0)
                        Rectangle().fill(Color.black.opacity(0.25)).frame(width: 10)
                    }
                    .frame(width: max(8, x1 - x0), height: cycleH - 4)
                    .offset(x: x0, y: 2)
                }
                .onTapGesture { session.toggleLoop() }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                let beat = startBeat + Double(g.location.x / ppb)
                if g.startLocation.y < cycleH {
                    switch cycleDrag {
                    case .none:
                        let sx = g.startLocation.x
                        if abs(sx - x0) < 14 { cycleDrag = .left }
                        else if abs(sx - x1) < 14 { cycleDrag = .right }
                        else if sx > x0 && sx < x1 { cycleDrag = .body(offset: startBeat + Double(sx / ppb) - loop.loopStartBeats) }
                        else { cycleDrag = .right; session.setLoopRange(start: startBeat + Double(sx / ppb), end: beat, commit: false) }
                    case .left: session.setLoopRange(start: min(beat, loop.loopEndBeats - beatsPerBar), end: loop.loopEndBeats, commit: false)
                    case .right: session.setLoopRange(start: loop.loopStartBeats, end: max(beat, loop.loopStartBeats + beatsPerBar), commit: false)
                    case .body(let off):
                        let len = loop.loopEndBeats - loop.loopStartBeats
                        let ns = max(0, beat - off)
                        session.setLoopRange(start: ns, end: ns + len, commit: false)
                    }
                }
            }
            .onEnded { g in
                if g.startLocation.y < cycleH {
                    if case .none = cycleDrag {} else { session.setLoopRange(start: loop.loopStartBeats, end: loop.loopEndBeats, commit: true) }
                    cycleDrag = .none
                } else {
                    locate(max(0, startBeat + Double(g.location.x / ppb)))
                }
            })
    }
}

private struct GridView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let startBeat: Double
    let visibleBeats: Double
    let beatsPerBar: Double
    let pointsPerBeat: Double

    var body: some View {
        Canvas { context, size in
            // Lines at the zoom's grid (Logic-style: finer as you zoom in, down to 1/128 note);
            // bars strongest, beats medium, finer lines faint.
            let ppb = CGFloat(pointsPerBeat)
            let step = ZoomGrid.lineBeats(pointsPerBeat: pointsPerBeat, beatsPerBar: beatsPerBar)
            var b = (startBeat / step).rounded(.down) * step
            let end = startBeat + visibleBeats
            while b <= end {
                let isBar = abs(b / beatsPerBar - (b / beatsPerBar).rounded()) < 1e-6
                let isBeat = abs(b - b.rounded()) < 1e-6
                let x = CGFloat(b - startBeat) * ppb
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                let c = isBar ? Hardware.textSecondary.opacity(0.6) : (isBeat ? Hardware.textSecondary.opacity(0.28) : Hardware.textSecondary.opacity(0.13))
                context.stroke(path, with: .color(c), lineWidth: isBar ? 1 : 0.6)
                b += step
            }
        }
    }
}

/// The playhead. Grab its head in the ruler (or the line itself) and drag to move it; it snaps
/// to the arrangement snap and follows your finger while playing too.
private struct PlayheadView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let startBeat: Double
    let pointsPerBeat: Double
    let height: CGFloat
    @EnvironmentObject var clock: DisplayClock
    @EnvironmentObject var session: Session
    @State private var dragBeat: Double? = nil
    @State private var grabBeat: Double = 0

    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { TransportReader(clock.position) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        let beat = dragBeat ?? clock.transport.positionBeats
        let x = CGFloat(beat - startBeat) * CGFloat(pointsPerBeat)
        ZStack(alignment: .top) {
            Rectangle().fill(Hardware.amber).frame(width: 2, height: height)
            // Head: a grab handle sitting in the ruler.
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 18, y: 0))
                p.addLine(to: CGPoint(x: 18, y: 12)); p.addLine(to: CGPoint(x: 9, y: 20)); p.addLine(to: CGPoint(x: 0, y: 12))
                p.closeSubpath()
            }
            .fill(Hardware.amber)
            .frame(width: 18, height: 20)
            .shadow(color: .black.opacity(0.5), radius: 1, y: 1)
        }
        .frame(width: 28, height: height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { g in
                if dragBeat == nil { grabBeat = clock.transport.positionBeats }
                let raw = max(0, grabBeat + Double(g.translation.width) / pointsPerBeat)
                let b = session.snapBeat(raw)
                dragBeat = b
                session.locate(beats: b)
            }
            .onEnded { _ in dragBeat = nil })
        .offset(x: x - 14)
        .opacity(x < -1 ? 0 : 1)
        .allowsHitTesting(x >= -1)
    }
}

// MARK: - One lane with its regions

private struct TrackLaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let width: CGFloat
    let startBeat: Double
    let pointsPerBeat: Double
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session
    @State private var pencilPreview: (Double, Double)? = nil

    private func beat(at x: CGFloat) -> Double { startBeat + Double(x) / pointsPerBeat }

    /// Drag on an empty part of the lane: Pointer draws the drag-select box (selects every
    /// region it touches, on any track); Pencil draws a new region as long as the drag;
    /// Marquee selects a time range (across the tracks the finger passes). The drag reads the
    /// lanes' content space: x matches this lane's, y runs down across all the lanes.
    private var emptyLaneDrag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(RubberBandDrag.space))
            .onChanged { g in
                let a = beat(at: g.startLocation.x), b = beat(at: g.location.x)
                switch session.activeTool(.tracks) {
                case .pointer:
                    RubberBandDrag.changed(g, session: session, startBeat: startBeat, pointsPerBeat: pointsPerBeat)
                case .pencil:
                    let s = session.snapBeat(min(a, b)), e = max(session.snapBeat(max(a, b)), s + session.arrangementSnapBeats)
                    pencilPreview = (s, e)
                case .marquee:
                    session.tracksMarquee = TrackLaneView.marquee(session: session, from: track.id, rows: g.translation.height, laneHeight: track.laneHeight, a: a, b: b)
                default: break
                }
            }
            .onEnded { _ in
                RubberBandDrag.ended(session)
                if let p = pencilPreview { session.addEmptyRegion(trackID: track.id, startBeat: p.0, lengthBeats: p.1 - p.0) }
                pencilPreview = nil
            }
    }

    /// A Marquee range from beat `a` to `b`, on the track the drag began on and every track the
    /// finger has passed (rows by the lane height).
    static func marquee(session: Session, from trackID: UUID, rows dy: CGFloat, laneHeight: Double, a: Double, b: Double) -> MarqueeRange {
        let tracks = session.project.arrangeTracks
        let i0 = tracks.firstIndex { $0.id == trackID } ?? 0
        let rows = Int((Double(dy) / max(laneHeight + 2, 24)).rounded())
        let lo = max(0, min(i0, i0 + rows)), hi = min(tracks.count - 1, max(i0, i0 + rows))
        let ids = lo <= hi ? tracks[lo...hi].map(\.id) : [trackID]
        return MarqueeRange(tracks: ids, start: max(0, session.snapBeat(min(a, b))), end: session.snapBeat(max(a, b)))
    }

    /// The Marquee band on this lane: click to play just that section, double-click to split
    /// the regions at its edges.
    @ViewBuilder private var marqueeOverlay: some View {
        if let m = session.tracksMarquee, m.tracks.contains(track.id), m.end > m.start {
            Rectangle().fill(Color.white.opacity(0.16))
                .overlay(Rectangle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
                .frame(width: CGFloat((m.end - m.start) * pointsPerBeat))
                .offset(x: CGFloat((m.start - startBeat) * pointsPerBeat))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { session.isolateMarquee(m) }
                .onTapGesture { session.playRange(m) }
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(session.isTrackSelected(track.id) ? Hardware.accent.opacity(0.08) : Color.clear)
                .contentShape(Rectangle())
                .gesture(emptyLaneDrag)
                // Where the pointer is, so the menu's Create … Region lands on the clicked bar.
                .onContinuousHover { phase in
                    if case .active(let p) = phase { session.arrangeMenuBeat = beat(at: p.x) }
                }
                .dawContextMenu { ArrangementMenu(trackID: track.id) }
                .simultaneousGesture(SpatialTapGesture().onEnded { e in
                    session.select(track.id); session.selectedRegionID = nil; session.tracksMarquee = nil
                    // Pencil tap on an empty lane: a new one-bar region there.
                    if session.activeTool(.tracks) == .pencil {
                        session.addEmptyRegion(trackID: track.id, startBeat: beat(at: e.location.x), lengthBeats: session.beatsPerBar)
                    }
                })
            // Track stacks: the stack's colour across its main and subtracks, its name on the
            // main's lane, and (collapsed) where the subtracks' regions are. Decoration only.
            StackLaneBand(track: track, width: width, startBeat: startBeat, pointsPerBeat: pointsPerBeat)
                .allowsHitTesting(false)
            ForEach(track.regions) { region in
                RegionView(track: track, region: region, startBeat: startBeat, pointsPerBeat: pointsPerBeat, onRename: onRename)
            }
            marqueeOverlay
            if let pending = pencilPreview {
                RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: max(4, CGFloat((pending.1 - pending.0) * pointsPerBeat)))
                    .offset(x: CGFloat((pending.0 - startBeat) * pointsPerBeat))
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
        .onDrop(of: [.text, .plainText], isTargeted: nil) { providers, location in
            DragPayload.load(from: providers) { payload in
                session.drop(payload, onTrack: track.id, atBeat: session.snapBeat(startBeat + Double(location.x) / pointsPerBeat))
            }
        }
    }
}

/// A stack's colour on the lanes (Model/TrackStacks.swift): a tinted band with the stack's name
/// on the main's lane, a lighter tint on each subtrack's, and on a collapsed main a bar for
/// every region inside the stack, so it still shows where the music is.
private struct StackLaneBand: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let width: CGFloat
    let startBeat: Double
    let pointsPerBeat: Double
    @EnvironmentObject var session: Session

    var body: some View {
        let p = session.project
        if track.isStackMain {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(track.color.color.opacity(0.16))
                if track.stackCollapsed {
                    let inside = Set(p.stackDescendantIDs(of: track.id))
                    let regions = p.tracks.filter { inside.contains($0.id) }.flatMap(\.regions)
                    ForEach(regions) { r in
                        RoundedRectangle(cornerRadius: 2).fill(track.color.color.opacity(0.55))
                            .frame(width: max(3, CGFloat(r.lengthBeats * pointsPerBeat)), height: 6)
                            .offset(x: CGFloat((r.startBeats - startBeat) * pointsPerBeat), y: CGFloat(track.laneHeight) - 14)
                    }
                }
                Text(track.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(track.color.color)
                    .lineLimit(1)
                    .frame(width: width, height: CGFloat(track.laneHeight))
            }
            .frame(width: width, height: CGFloat(track.laneHeight), alignment: .topLeading)
            .clipped()
        } else if let parent = track.stackParentID, let main = p.tracks.first(where: { $0.id == parent }) {
            Rectangle().fill(main.color.color.opacity(0.07))
                .frame(width: width, height: CGFloat(track.laneHeight))
        }
    }
}

/// Pointer drag-select on empty lane space (lanes and the space under the last track share it).
enum RubberBandDrag {
    static let space = "tracksLanesContent"

    static func changed(_ g: DragGesture.Value, session: Session, startBeat: Double, pointsPerBeat: Double) {
        if session.rubberBandCancelled { return }
        if session.touchScrollActive {
            // Two fingers: this is a scroll, not a selection.
            if let base = session.rubberBandBase { session.cancelRubberBand(restoring: base) }
            session.rubberBandCancelled = true
            return
        }
        if session.rubberBandBase == nil {
            let current = session.selectedRegionIDs.isEmpty ? Set(session.selectedRegionID.map { [$0] } ?? []) : session.selectedRegionIDs
            session.rubberBandBase = session.shiftHeld ? current : []
        }
        let band = RubberBand(startBeat: max(0, startBeat + Double(g.startLocation.x) / pointsPerBeat),
                              endBeat: max(0, startBeat + Double(g.location.x) / pointsPerBeat),
                              startY: Double(g.startLocation.y), endY: Double(g.location.y))
        session.updateRubberBand(band, keeping: session.rubberBandBase ?? [])
    }

    static func ended(_ session: Session) {
        session.endRubberBand()
        session.rubberBandBase = nil
        session.rubberBandCancelled = false
    }
}

/// The drag-select box, drawn in the lanes' content space while a drag-select is on.
private struct RubberBandBox: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let startBeat: Double
    let pointsPerBeat: Double
    @EnvironmentObject var session: Session

    var body: some View {
        if let b = session.rubberBand {
            Rectangle().fill(Hardware.accent.opacity(0.14))
                .overlay(Rectangle().strokeBorder(Hardware.accent, lineWidth: 1))
                .frame(width: max(1, CGFloat((b.highBeat - b.lowBeat) * pointsPerBeat)), height: max(1, CGFloat(b.bottom - b.top)))
                .offset(x: CGFloat((b.lowBeat - startBeat) * pointsPerBeat), y: CGFloat(b.top))
        }
    }
}

private struct RegionView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let region: Region
    let startBeat: Double
    let pointsPerBeat: Double
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session
    @State private var dragStartBeat: Double? = nil
    @State private var dragMode: Mode = .none
    /// The drag the first finger started was taken back when a second finger landed (a scroll).
    @State private var takenBack = false
    /// Where that drag began: a drag from anywhere else is a new touch (if a cancelled touch never
    /// sent its end, the take-back doesn't block the next drag).
    @State private var takenBackStart: CGPoint = .zero
    @State private var dragDY: CGFloat = 0

    private enum Mode { case none, move, copy, trimLeft, trimRight, stretchLeft, stretchRight, scissors, loop, marquee, fadeIn, fadeOut }
    @State private var dragDX: CGFloat = 0
    /// ⌥-drag of an edge: the clip as it was when the stretch began.
    @State private var stretchOriginal: Region? = nil
    /// Scissors held down: where the cut will land (song beats, already on the snap).
    @State private var cutPreviewBeat: Double? = nil
    /// Dragging one region of a multi-selection: every selected region as it was at the start.
    @State private var group: [UUID: (track: UUID, region: Region)]? = nil

    /// Another selected region is being dragged: how far this one is drawn from where it sits.
    private var follow: CGSize {
        guard dragMode == .none, let g = session.regionGroupDrag, !g.copy, g.ids.contains(region.id) else { return .zero }
        return CGSize(width: g.dx, height: g.dy)
    }

    /// ⌥-drag: where this region's copy is drawn (the original stays where it is), or nil.
    private var copyGhost: CGSize? {
        if dragMode == .copy { return CGSize(width: dragDX, height: dragDY) }
        guard let g = session.regionGroupDrag, g.copy, g.ids.contains(region.id) else { return nil }
        return CGSize(width: g.dx, height: g.dy)
    }

    private var x: CGFloat { CGFloat(region.startBeats - startBeat) * CGFloat(pointsPerBeat) }
    private var w: CGFloat { max(6, CGFloat(region.lengthBeats) * CGFloat(pointsPerBeat)) }
    private var isSelected: Bool { session.selectedRegionID == region.id || session.selectedRegionIDs.contains(region.id) }
    /// Name and Color › Color: the region's own color, else the track's.
    /// Settings › App › View › Region Color: Individual (the region's own colour, else the
    /// track's) or As Track Color (always the track's).
    private var tint: Color {
        AppSettings.shared.regionColor == .asTrackColor ? track.color.color : (region.color ?? track.color).color
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                // Flat and square-cornered (Tyrone, 2026-11-04): one fill, one outline, no gradient.
                Rectangle()
                    .fill(tint.darker(0.12).opacity(region.muted ? 0.3 : 0.92))
                    .overlay(Rectangle().strokeBorder(isSelected ? Hardware.textPrimary : tint.darker(0.35), lineWidth: isSelected ? 2 : 1))
                content(height: h)
                    .clipShape(Rectangle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(region.name + (region.looped ? " ⟳" : ""))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textPrimary).shadow(color: .black.opacity(0.5), radius: 1)
                        .lineLimit(1)
                    // Key Detect / tempo label on an analysed audio clip.
                    if let tag = session.analysisLabel(for: region) {
                        Text(tag).font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.black.opacity(0.85))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.85)))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 4).padding(.top, 2)
                // Start and end grabbers on every clip: drag to resize, ⌥-drag to stretch.
                edgeGrabber(height: h)
                edgeGrabber(height: h).offset(x: w - CGFloat(RegionEdge.zone(width: Double(w))))
                // Top-right handle (shown on the selected region).
                if isSelected {
                    handle.offset(x: w - 10, y: 0)
                }
                // A region-menu job on this clip (Tempo Detect, Pitch Detection, Stem
                // Separation, MIDI Extraction…): its progress bar, inside the region's bottom edge.
                if let job = session.regionProgress(for: region) {
                    ClipProgressBar(progress: job, width: w)
                        .padding(.horizontal, 3).padding(.bottom, 3)
                        .frame(width: w, height: h, alignment: .bottom)
                }
            }
            .overlay(alignment: .topLeading) { fades(height: h) }
            .overlay(alignment: .topLeading) { cutLine(height: h) }
            // A frozen track plays its render: its regions show dimmed with a snowflake.
            .overlay(alignment: .topTrailing) {
                if track.frozenClipID != nil {
                    Image(systemName: "snowflake").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.9)).padding(4)
                }
            }
            .opacity(track.frozenClipID != nil ? 0.7 : 1)
            .frame(width: w, height: h)
            // Right-click, two-finger click / tap, or touch-and-hold: Logic's region menu. Set
            // before the offset so the menu's area sits where the region is drawn (after it, the
            // area stayed at the lane's left edge and the lane's menu opened instead).
            .dawContextMenu { RegionMenu(track: track, region: region, onRename: onRename) }
            // Right-click / Control-click on a region that isn't picked selects it first (Logic).
            .onDAWContextMenuOpen { _ in
                if !isSelected { session.selectTrackForRegion(track.id); session.selectedRegionID = region.id; session.tracksMarquee = nil }
            }
            // ⌥-drag copy: an outline of the copy where it will land, the original stays put
            // (a drag preview, takes no touches).
            .overlay(alignment: .topLeading) {
                if let ghost = copyGhost {
                    Rectangle().fill(tint.opacity(0.45))
                        .overlay(Rectangle().strokeBorder(Hardware.textPrimary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                        .overlay(alignment: .topLeading) {
                            Label(region.name, systemImage: "plus.square.on.square").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Hardware.textPrimary).lineLimit(1).padding(.horizontal, 4).padding(.top, 2)
                        }
                        .frame(width: w, height: h)
                        .offset(x: ghost.width, y: ghost.height)
                        .allowsHitTesting(false)
                }
            }
            .offset(x: x + (dragMode == .copy ? 0 : dragDX) + follow.width, y: (dragMode == .copy ? 0 : dragDY) + follow.height)
            .zIndex(dragDY == 0 && dragDX == 0 && follow == .zero && copyGhost == nil ? 0 : 10)
            .gesture(regionDrag(height: h))
            .simultaneousGesture(SpatialTapGesture().onEnded { e in
                session.selectTrackForRegion(track.id)
                // Shift-click adds the region to the selection or takes it out.
                if session.shiftHeld, session.trackTool == .pointer, session.activeTool(.tracks) == .pointer {
                    session.toggleRegionInSelection(region.id)
                } else {
                    session.selectedRegionID = region.id
                }
                session.tracksMarquee = nil
                // Scissors (⌘ tool, touch tool, or the toolbar's split): cut where clicked.
                if session.activeTool(.tracks) == .scissors || session.trackTool == .split {
                    session.splitRegion(trackID: track.id, atBeat: startBeat + Double((x + e.location.x) / CGFloat(pointsPerBeat)))
                } else if session.trackTool == .text { onRename(region) }
            })
        }
    }

    /// Fade-in / fade-out drawn over an audio region: the faded corner darkened, curve on top.
    @ViewBuilder private func fades(height h: CGFloat) -> some View {
        if region.kind == .audio, region.fadeInBeats > 0 || region.fadeOutBeats > 0 {
            let fi = CGFloat(region.fadeInBeats * pointsPerBeat), fo = CGFloat(region.fadeOutBeats * pointsPerBeat)
            Canvas { ctx, sz in
                func curve(from x0: CGFloat, to x1: CGFloat, rising: Bool) -> Path {
                    var p = Path()
                    for i in 0...24 {
                        let t = CGFloat(i) / 24
                        let g = sin((rising ? t : 1 - t) * .pi / 2)
                        let pt = CGPoint(x: x0 + (x1 - x0) * t, y: sz.height * (1 - g))
                        if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                    return p
                }
                if fi > 0 {
                    var shade = curve(from: 0, to: fi, rising: true); shade.addLine(to: CGPoint(x: fi, y: 0)); shade.addLine(to: .zero); shade.closeSubpath()
                    ctx.fill(shade, with: .color(.black.opacity(0.45)))
                    ctx.stroke(curve(from: 0, to: fi, rising: true), with: .color(Hardware.textPrimary), lineWidth: 1.5)
                }
                if fo > 0 {
                    let x0 = sz.width - fo
                    var shade = curve(from: x0, to: sz.width, rising: false); shade.addLine(to: CGPoint(x: sz.width, y: 0)); shade.addLine(to: CGPoint(x: x0, y: 0)); shade.closeSubpath()
                    ctx.fill(shade, with: .color(.black.opacity(0.45)))
                    ctx.stroke(curve(from: x0, to: sz.width, rising: false), with: .color(Hardware.textPrimary), lineWidth: 1.5)
                }
            }
            .frame(width: w, height: h)
            .allowsHitTesting(false)
        }
    }

    /// One edge grabber: a darker band the width of the grab zone with a grip line.
    private func edgeGrabber(height h: CGFloat) -> some View {
        let z = CGFloat(RegionEdge.zone(width: Double(w)))
        return ZStack {
            Rectangle().fill(Color.black.opacity(isSelected ? 0.30 : 0.18))
            Capsule().fill(Hardware.textPrimary.opacity(isSelected ? 0.95 : 0.55)).frame(width: 3, height: min(22, h * 0.5))
        }
        .frame(width: z, height: h)
        .allowsHitTesting(false)
    }

    /// Scissors held down: a line where the cut will land (it follows the snap).
    @ViewBuilder private func cutLine(height h: CGFloat) -> some View {
        if let b = cutPreviewBeat, b > region.startBeats, b < region.endBeats {
            let cx = CGFloat(b - region.startBeats) * CGFloat(pointsPerBeat)
            ZStack(alignment: .top) {
                Rectangle().fill(Color.white).frame(width: 2, height: h)
                Image(systemName: "scissors").font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .padding(2).background(Circle().fill(Color.black.opacity(0.7))).offset(y: -2)
            }
            .offset(x: cx - 1)
            .allowsHitTesting(false)
        }
    }

    private var handle: some View {
        RoundedRectangle(cornerRadius: 2).fill(Hardware.textPrimary).frame(width: 10, height: 10)
    }

    @ViewBuilder private func content(height: CGFloat) -> some View {
        if region.kind == .audio, let buffer = session.engine.playBuffer(for: region) {
            RegionWaveformView(buffer: buffer, region: region, tempo: session.project.tempo, sampleRate: session.engine.sampleRate, color: tint.lighter(0.45),
                               markers: session.sliceMarkerBeats(for: region))
        } else if region.kind == .midi {
            MiniNotesView(region: region, beatsPerBar: session.beatsPerBar, color: tint.lighter(0.55))
        }
    }

    /// Puts the region (and a dragged group) back where the drag found it and clears the drag.
    private func takeBackDrag(from start: CGPoint) {
        session.cancelLiveEdit()
        if case .marquee = dragMode { session.tracksMarquee = nil }
        dragMode = .none
        dragStartBeat = nil
        stretchOriginal = nil
        if group != nil { session.regionGroupDrag = nil }
        group = nil
        cutPreviewBeat = nil
        dragDY = 0
        dragDX = 0
        takenBack = true
        takenBackStart = start
    }

    private func regionDrag(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { g in
                // Two fingers on the screen are a scroll, not a region drag. A drag the first finger
                // already started is taken back (no undo step) the moment the second lands.
                if takenBack {
                    if g.startLocation == takenBackStart { return }
                    takenBack = false
                }
                if session.touchScrollActive || session.touchPinchActive {
                    if dragMode != .none { takeBackDrag(from: g.startLocation) }
                    return
                }
                let beatAtFinger = startBeat + Double((x + g.location.x) / CGFloat(pointsPerBeat))
                if dragMode == .none {
                    session.selectTrackForRegion(track.id)
                    if session.shiftHeld && !isSelected && session.activeTool(.tracks) == .pointer {
                        // Shift-drag on a region that isn't picked: it joins the selection and
                        // they all move (or, with ⌥, copy) together.
                        session.toggleRegionInSelection(region.id)
                    } else {
                        session.selectedRegionID = region.id
                    }
                    dragStartBeat = region.startBeats
                    let start = g.startLocation
                    let tool = session.activeTool(.tracks)
                    if tool == .scissors || session.trackTool == .split {
                        // Hold and slide: the cut line follows the finger on the snap; let go to cut.
                        dragMode = .scissors
                        cutPreviewBeat = session.scissorsBeat(beatAtFinger)
                        return
                    }
                    switch tool {
                    case .marquee:
                        dragMode = .marquee
                    case .fade where region.kind == .audio:
                        dragMode = start.x < w / 2 ? .fadeIn : .fadeOut
                    default:
                        switch session.trackTool {
                        case .loop:
                            dragMode = .loop
                        default:
                            // Start / end grabbers: resize; with ⌥ (or the Stretch tool) a MIDI clip's notes
                            // stretch to fit, and an audio clip is time-stretched (Follow Tempo, pitch kept).
                            let stretch = session.optionHeld || session.trackTool == .stretch
                            switch RegionEdge.hit(x: Double(start.x), width: Double(w)) {
                            case .start: dragMode = stretch ? .stretchLeft : .trimLeft
                            case .end: dragMode = stretch ? .stretchRight : .trimRight
                            case .middle: dragMode = session.optionHeld ? .copy : .move   // ⌥-drag copies
                            }
                            if stretch { stretchOriginal = region }
                        }
                    }
                    // Part of a multi-selection: moves, copies and trims carry the others along.
                    if [.move, .copy, .trimLeft, .trimRight].contains(dragMode), let ids = session.groupSelection(containing: region.id) {
                        group = session.regionOrigins(ids)
                    }
                }
                switch dragMode {
                case .copy:
                    // The copy is drawn where it will land: on the snap, like a move.
                    let target = (dragStartBeat ?? region.startBeats) + Double(g.translation.width / CGFloat(pointsPerBeat))
                    dragDX = CGFloat((session.snapBeat(target) - region.startBeats) * pointsPerBeat)
                    dragDY = g.translation.height
                    if let group { session.regionGroupDrag = RegionGroupDrag(ids: Set(group.keys), dx: dragDX, dy: dragDY, copy: true) }
                case .marquee:
                    let a = startBeat + Double((x + g.startLocation.x) / CGFloat(pointsPerBeat))
                    session.tracksMarquee = TrackLaneView.marquee(session: session, from: track.id, rows: g.translation.height,
                                                                  laneHeight: track.laneHeight, a: a, b: beatAtFinger)
                case .fadeIn:
                    session.setFade(region.id, trackID: track.id, fadeIn: session.snapBeat(beatAtFinger) - region.startBeats, commit: false)
                case .fadeOut:
                    session.setFade(region.id, trackID: track.id, fadeOut: region.endBeats - session.snapBeat(beatAtFinger), commit: false)
                case .move:
                    let target = (dragStartBeat ?? region.startBeats) + Double(g.translation.width / CGFloat(pointsPerBeat))
                    if let group {
                        session.moveRegionGroup(group, anchor: region.id, toBeat: target, rows: 0, commit: false)
                        session.regionGroupDrag = RegionGroupDrag(ids: Set(group.keys), dx: 0, dy: g.translation.height)
                    } else {
                        session.moveRegion(region.id, trackID: track.id, toBeat: target, commit: false)
                    }
                    dragDY = g.translation.height     // follows the finger up/down to another track
                case .trimLeft:
                    if let group { session.trimRegionGroup(group, anchor: region.id, leftEdgeTo: beatAtFinger, commit: false) }
                    else { session.trimRegion(region.id, trackID: track.id, leftEdgeTo: beatAtFinger, commit: false) }
                case .trimRight:
                    if let group { session.trimRegionGroup(group, anchor: region.id, rightEdgeTo: beatAtFinger, commit: false) }
                    else { session.trimRegion(region.id, trackID: track.id, rightEdgeTo: beatAtFinger, commit: false) }
                case .loop:
                    session.loopRegion(region.id, trackID: track.id, rightEdgeTo: beatAtFinger, commit: false)
                case .stretchLeft:
                    if let o = stretchOriginal { session.stretchRegion(region.id, trackID: track.id, original: o, leftEdgeTo: beatAtFinger, commit: false) }
                case .stretchRight:
                    if let o = stretchOriginal { session.stretchRegion(region.id, trackID: track.id, original: o, rightEdgeTo: beatAtFinger, commit: false) }
                case .scissors:
                    cutPreviewBeat = session.scissorsBeat(beatAtFinger)
                case .none:
                    break
                }
            }
            .onEnded { g in
                if takenBack || session.touchScrollActive || session.touchPinchActive {
                    if dragMode != .none { takeBackDrag(from: g.startLocation) }
                    takenBack = false
                    return
                }
                let beatAtFinger = startBeat + Double((x + g.location.x) / CGFloat(pointsPerBeat))
                switch dragMode {
                case .move:
                    let target = (dragStartBeat ?? region.startBeats) + Double(g.translation.width / CGFloat(pointsPerBeat))
                    let rows = Int((Double(g.translation.height) / max(track.laneHeight + 2, 24)).rounded())
                    if let group {
                        session.moveRegionGroup(group, anchor: region.id, toBeat: target, rows: rows, commit: true)
                    } else if rows != 0 {
                        session.moveRegion(region.id, fromTrack: track.id, rows: rows, toBeat: target)
                    } else {
                        session.moveRegion(region.id, trackID: track.id, toBeat: target, commit: true)
                    }
                case .copy:
                    let target = (dragStartBeat ?? region.startBeats) + Double(g.translation.width / CGFloat(pointsPerBeat))
                    let rows = Int((Double(g.translation.height) / max(track.laneHeight + 2, 24)).rounded())
                    if let group { session.copyRegionGroup(group, anchor: region.id, toBeat: target, rows: rows) }
                    else { session.copyRegion(region.id, fromTrack: track.id, rows: rows, toBeat: target) }
                case .trimLeft:
                    if let group { session.trimRegionGroup(group, anchor: region.id, leftEdgeTo: beatAtFinger, commit: true) }
                    else { session.trimRegion(region.id, trackID: track.id, leftEdgeTo: beatAtFinger, commit: true) }
                case .trimRight:
                    if let group { session.trimRegionGroup(group, anchor: region.id, rightEdgeTo: beatAtFinger, commit: true) }
                    else { session.trimRegion(region.id, trackID: track.id, rightEdgeTo: beatAtFinger, commit: true) }
                case .loop: session.loopRegion(region.id, trackID: track.id, rightEdgeTo: beatAtFinger, commit: true)
                case .stretchLeft:
                    if let o = stretchOriginal { session.stretchRegion(region.id, trackID: track.id, original: o, leftEdgeTo: beatAtFinger, commit: true) }
                case .stretchRight:
                    if let o = stretchOriginal { session.stretchRegion(region.id, trackID: track.id, original: o, rightEdgeTo: beatAtFinger, commit: true) }
                case .scissors:
                    session.splitRegion(trackID: track.id, atBeat: beatAtFinger)
                case .fadeIn:
                    session.setFade(region.id, trackID: track.id, fadeIn: session.snapBeat(beatAtFinger) - region.startBeats, commit: true)
                case .fadeOut:
                    session.setFade(region.id, trackID: track.id, fadeOut: region.endBeats - session.snapBeat(beatAtFinger), commit: true)
                case .marquee, .none: break
                }
                dragMode = .none
                dragStartBeat = nil
                stretchOriginal = nil
                if group != nil { session.regionGroupDrag = nil }
                group = nil
                cutPreviewBeat = nil
                dragDY = 0
                dragDX = 0
            }
    }
}

/// The audio region's waveform, from the clip's peak overview, trimmed and looped like the region.
private struct RegionWaveformView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let buffer: ClipBuffer
    let region: Region
    let tempo: Double
    let sampleRate: Double
    let color: Color
    /// Slice markers (song beats); warped ones are pinned to the grid (Model/FlexTimeEdits.swift).
    var markers: [(beat: Double, warped: Bool)] = []

    var body: some View {
        Canvas { context, size in
            // Slice markers under the waveform: thin lines, amber where Quantize pinned a hit to the grid.
            if region.lengthBeats > 0 {
                for m in markers {
                    let x = CGFloat((m.beat - region.startBeats) / region.lengthBeats) * size.width
                    guard x > 0, x < size.width else { continue }
                    context.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)),
                                 with: .color(m.warped ? Hardware.amber.opacity(0.9) : Color.white.opacity(0.45)))
                }
            }
            let peaks = buffer.peaks
            guard !peaks.isEmpty, size.width > 0 else { return }
            // The clip's length in beats at the song tempo (the buffer is at the engine's rate).
            let contentBeats = max(0.001, Double(buffer.frames) / max(sampleRate, 1) * tempo / 60)
            let columns = Int(size.width)
            var path = Path()
            let mid = size.height / 2
            for col in 0..<columns {
                let beatInRegion = region.offsetBeats + Double(col) / Double(columns) * region.lengthBeats
                var t = beatInRegion / contentBeats
                if region.looped { t = t.truncatingRemainder(dividingBy: 1) }
                guard t >= 0, t < 1 else { continue }
                let p = CGFloat(peaks[min(peaks.count - 1, Int(t * Double(peaks.count)))])
                let hh = max(1, p * (size.height / 2 - 2))
                path.move(to: CGPoint(x: CGFloat(col), y: mid - hh))
                path.addLine(to: CGPoint(x: CGFloat(col), y: mid + hh))
            }
            context.stroke(path, with: .color(color), lineWidth: 1)
        }
        .padding(.top, 12)
    }
}

/// A MIDI region's notes, as thin bars (looped repeats drawn the way the player plays them).
private struct MiniNotesView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let region: Region
    let beatsPerBar: Double
    let color: Color

    var body: some View {
        Canvas { context, size in
            let notes = region.notes
            guard !notes.isEmpty, size.width > 0 else { return }
            let lo = notes.map(\.pitch).min() ?? 48, hi = max((notes.map(\.pitch).max() ?? 72) + 1, lo + 12)
            let rowH = (size.height - 14) / CGFloat(hi - lo)
            let ppb = size.width / CGFloat(max(region.lengthBeats, 0.001))
            let period = region.looped ? max(region.loopLengthBeats > 0 ? region.loopLengthBeats : region.lengthBeats, Region.minimumLengthBeats) : .infinity
            var pass = 0.0
            repeat {
                let windowEnd = min(period, region.lengthBeats - pass)
                for n in notes {
                    let start = n.startBeats - region.offsetBeats
                    guard start >= 0, start < windowEnd else { continue }
                    let len = min(n.lengthBeats, windowEnd - start)
                    let rect = CGRect(x: CGFloat(start + pass) * ppb, y: 12 + CGFloat(hi - 1 - n.pitch) * rowH,
                                      width: max(1, CGFloat(len) * ppb), height: max(1, rowH - 1))
                    context.fill(Path(rect), with: .color(color))
                }
                if period == .infinity { break }
                pass += period
            } while pass < region.lengthBeats && pass < 10_000
        }
    }
}

// MARK: - Two-finger scroll and pinch (UIKit recognizers; single touches pass through)

private struct TracksGestures: UIViewRepresentable {
    let pan: (CGFloat, CGFloat) -> Void
    /// Zoom by `scale`: time (true) or track height (false), around `anchorX` (points from the lanes' left).
    let pinch: (CGFloat, Bool, CGFloat) -> Void
    /// Two fingers held still: the touch tool bubble (global point).
    var touchHold: ((CGPoint) -> Void)? = nil
    /// A finger pinch started / ended (the trackpad zoom stands aside meanwhile).
    var touchPinch: ((Bool) -> Void)? = nil
    /// A two-finger scroll started / ended (a one-finger drag-select stands aside meanwhile).
    var touchScroll: ((Bool) -> Void)? = nil
    /// A trackpad scroll with ⌘ held (a Command-swipe): the ⌘ tool pie stays shut.
    var commandScroll: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ v: HostView, context: Context) { context.coordinator.parent = self }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        private weak var attachedTo: UIView?
        private var recognizers: [UIGestureRecognizer] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if attachedTo !== window { attach() }
        }

        /// On the WINDOW, as the piano roll's (Editors/PianoRollView.swift, RollGestures):
        /// SwiftUI delivers touches to its hosting view, never to the small wrapper around this
        /// view, so recognizers on the superview could miss them on the iPad. The delegate keeps
        /// them to touches and trackpad scrolls over the lanes (`RollGestures.covers`).
        private func attach() {
            guard let co = coordinator else { return }
            if attachedTo === window, window != nil, !recognizers.isEmpty { return }
            if let old = attachedTo { for r in recognizers { old.removeGestureRecognizer(r) } }
            recognizers.removeAll(); attachedTo = nil
            guard let host = window else { return }
            co.area = self
            // Every finger on the lanes, from the first contact, never claimed and never stopped
            // by a region's or note's own drag (the piano roll's tracker): this is what lets two
            // fingers scroll from anywhere, over regions too. The pan and the pinch below report
            // the same fingers; TwoFingerSession counts each finger move once.
            let fingers = TwoFingerTracker(target: nil, action: nil)
            fingers.delegate = co
            fingers.onChange = { [weak co, weak fingers] in if let co, let fingers { co.fingersChanged(fingers) } }
            let pan = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.panned(_:)))
            pan.minimumNumberOfTouches = 2
            pan.maximumNumberOfTouches = 2
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = co
            let pinch = UIPinchGestureRecognizer(target: co, action: #selector(Coordinator.pinched(_:)))
            pinch.cancelsTouchesInView = false
            pinch.delaysTouchesEnded = false
            pinch.delegate = co
            // Trackpad / mouse (UI/Trackpad.swift): two-finger scroll moves the view on one axis,
            // ⌘ swaps the axes, ⌥ zooms (Shift: time and track height). Pinch arrives as `pinch`.
            let scroll = UIPanGestureRecognizer(target: co, action: #selector(Coordinator.scrolled(_:)))
            scroll.allowedScrollTypesMask = .all
            scroll.allowedTouchTypes = []
            scroll.delegate = co
            let hold = UILongPressGestureRecognizer(target: co, action: #selector(Coordinator.held(_:)))
            hold.numberOfTouchesRequired = 2
            hold.minimumPressDuration = 0.45
            hold.allowableMovement = 12
            hold.cancelsTouchesInView = false
            hold.delegate = co
            host.addGestureRecognizer(fingers)
            host.addGestureRecognizer(pan)
            host.addGestureRecognizer(pinch)
            host.addGestureRecognizer(scroll)
            host.addGestureRecognizer(hold)
            recognizers = [fingers, pan, pinch, scroll, hold]
            attachedTo = host
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TracksGestures
        weak var area: UIView?
        var touchPinchActive: ((Bool) -> Void)? { parent.touchPinch }

        init(_ parent: TracksGestures) { self.parent = parent }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

        /// On the window these see every touch: only fingers that land on the lanes count.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let area, area.window != nil else { return false }
            return RollGestures.covers(area, touch.location(in: area))
        }

        /// A trackpad scroll or pinch (no touches) counts only with the pointer over the lanes.
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let area, area.window != nil else { return false }
            return RollGestures.covers(area, g.location(in: area))
        }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let area, area.bounds.contains(g.location(in: area)) else { return }
            parent.touchHold?(g.location(in: nil))
        }

        // MARK: Fingers on the screen (the piano roll's TwoFingerSession: scroll on one axis,
        // never diagonal, or zoom, decided once per touch; one finger move scrolls once however
        // many recognizers see it)

        private var session = TwoFingerSession()

        func fingersChanged(_ g: TwoFingerTracker) {
            guard let area else { return }
            let f = g.fingers
            let points = f.count >= 2 ? [f[0].location(in: area), f[1].location(in: area)] : []
            perform(session.report(.tracker, count: f.count, points: points))
        }

        @objc func panned(_ g: UIPanGestureRecognizer) {
            guard let area else { return }
            let live = g.state == .began || g.state == .changed
            let points = live && g.numberOfTouches >= 2 ? [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] : []
            perform(session.report(.pan, count: live ? g.numberOfTouches : 0, points: points,
                                   travelSoFar: g.state == .began ? g.translation(in: area) : .zero))
        }

        private func perform(_ events: [TwoFingerSession.Event]) {
            for e in events {
                switch e {
                case .fingers(let on):
                    // One-finger region drags, drag-select and the trackpad zoom stand aside.
                    parent.touchScroll?(on)
                    touchPinchActive?(on)
                case .pan(let d): parent.pan(d.x, d.y)
                case .zoom(let scale, let horizontal, let at): parent.pinch(CGFloat(scale), horizontal, at.x)
                case .zoomEnded: break
                }
            }
        }

        private var lastScroll: CGPoint = .zero
        private var scrollLock = TrackpadScrollLock()
        @objc func scrolled(_ g: UIPanGestureRecognizer) {
            guard let area else { return }
            let p = g.translation(in: area)
            switch g.state {
            case .began: lastScroll = .zero; scrollLock.begin()
            case .changed:
                let mods = g.modifierFlags
                if mods.contains(.command) { parent.commandScroll?() }
                if Trackpad.scrollZooms(mods) {
                    let dy = p.y - lastScroll.y
                    lastScroll = p
                    let f = CGFloat(Trackpad.scrollZoomFactor(dy: dy))
                    let axes = Trackpad.pinchAxes(shift: mods.contains(.shift))
                    let x = g.location(in: area).x
                    if axes.horizontal { parent.pinch(f, true, x) }
                    if axes.vertical { parent.pinch(f, false, x) }
                } else {
                    lastScroll = p
                    let d = scrollLock.step(translation: p, command: mods.contains(.command))
                    if d != .zero { parent.pan(d.x, d.y) }
                }
            default: break
            }
        }

        @objc func pinched(_ g: UIPinchGestureRecognizer) {
            // A trackpad pinch has no touches: the SwiftUI MagnificationGesture on the lanes takes
            // it (around the pointer; Shift adds track height). A finger pinch is one more view of
            // the fingers: fingers side by side zoom time, one above the other track height.
            guard let area, g.numberOfTouches >= 2 || session.holds(.pinch) else { return }
            let live = g.state == .began || g.state == .changed
            let points = live && g.numberOfTouches >= 2 ? [g.location(ofTouch: 0, in: area), g.location(ofTouch: 1, in: area)] : []
            perform(session.report(.pinch, count: live ? g.numberOfTouches : 0, points: points,
                                   spreadScale: g.state == .began ? max(g.scale, 0.0001) : 1))
        }
    }
}


// MARK: - Context menus (Logic Pro for iPad's, with what DAWBREAKER can do today)

/// A region's menu: Cut · Copy · Delete across the top, then Edit, Cycle, Name, Move, Trim,
/// Split and Loop / Mute.
private struct RegionMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let region: Region
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session

    var body: some View {
        ControlGroup {
            Button { session.cutRegion(region.id, trackID: track.id) } label: { Label("Cut", systemImage: "scissors") }
            Button { session.copyRegionToClipboard(region.id, trackID: track.id) } label: { Label("Copy", systemImage: "doc.on.doc") }
            Button { session.pasteRegion(onTrack: track.id, atBeat: session.playheadBeats) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                .disabled(session.regionClipboard == nil)
            Button(role: .destructive) {
                if session.selectedRegionIDs.count > 1, session.selectedRegionIDs.contains(region.id) { session.deleteSelectedRegions() }
                else { session.deleteRegion(region.id, trackID: track.id) }
            } label: { Label("Delete", systemImage: "trash") }
        }
        Button { session.loopRegion(region.id, trackID: track.id, rightEdgeTo: region.endBeats, commit: true) } label: {
            Label(region.looped ? "Loop Off" : "Loop", systemImage: "arrow.triangle.2.circlepath")
        }
        Button { session.splitRegion(trackID: track.id, atBeat: session.playheadBeats) } label: {
            Label("Split at Playhead", systemImage: "scissors")
        }
        .disabled(!(region.startBeats < session.playheadBeats && region.endBeats > session.playheadBeats))
        if let m = session.tracksMarquee, m.tracks.contains(track.id) {
            Button("Split at Marquee Selection") { session.isolateMarquee(m) }
        }
        Menu {
            Button { session.bounceInPlace(region.id, trackID: track.id) } label: { Label("Bounce in Place", systemImage: "waveform.badge.plus") }
            let joinCount = session.joinCandidates(trackID: track.id).count
            Button { session.joinRegions(trackID: track.id) } label: {
                Label(joinCount >= 2 ? "Join \(joinCount) Regions" : "Join (select with the Marquee)", systemImage: "rectangle.compress.vertical")
            }
            .disabled(joinCount < 2)
        } label: { Label("Bounce and Join", systemImage: "square.stack.3d.down.right") }
        Menu {
            Button("Rename…") { onRename(region) }
            Menu("Color") {
                if AppSettings.shared.regionColor == .asTrackColor {
                    // Regions show their track's colour (Settings › App › View): colour the track.
                    ForEach(TrackColor.allCases, id: \.self) { c in
                        Button(c.rawValue.capitalized) { session.setColor(track.id, c) }
                    }
                } else {
                    Button("Track Color") { session.setRegionColor(region.id, trackID: track.id, nil) }
                    ForEach(TrackColor.allCases, id: \.self) { c in
                        Button(c.rawValue.capitalized) { session.setRegionColor(region.id, trackID: track.id, c) }
                    }
                }
            }
        } label: { Label("Name and Color", systemImage: "paintpalette") }
        Button { session.setRegionMuted(region.id, trackID: track.id, !region.muted) } label: {
            Label(region.muted ? "Unmute Region" : "Mute Region", systemImage: region.muted ? "speaker.wave.2" : "speaker.slash")
        }
        if region.kind == .audio {
            Divider()
            AudioAnalysisMenuItems(regionID: region.id, trackID: track.id)
        }
        Divider()
        Menu("Edit") {
            Button("Duplicate") { session.duplicateRegion(region.id, trackID: track.id) }
        }
        Menu("Cycle") {
            Button("Set Cycle to Region") { session.setCycle(toRegion: region.id, trackID: track.id) }
        }
        Menu("Move") {
            Button("To Playhead") { session.moveRegion(region.id, trackID: track.id, toBeat: session.playheadBeats, commit: true) }
            Button("Nudge Left 1 Bar") { session.nudgeRegion(region.id, trackID: track.id, bars: -1) }
            Button("Nudge Right 1 Bar") { session.nudgeRegion(region.id, trackID: track.id, bars: 1) }
        }
        Menu("Trim") {
            Button("Start to Playhead") { session.trimRegion(region.id, trackID: track.id, leftEdgeTo: session.playheadBeats, commit: true) }
            Button("End to Playhead") { session.trimRegion(region.id, trackID: track.id, rightEdgeTo: session.playheadBeats, commit: true) }
        }
    }
}

/// A track's menu (long-press / right-click its header): new tracks, Duplicate, Delete,
/// Rename / Color / Icon, Configure Track Header, Freeze.
private struct TrackMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    @EnvironmentObject var session: Session

    /// Logic for iPad's track menu (Tyrone's screenshot, 2026-11-04). With several tracks
    /// selected every item acts on all of them (Model/TrackSelection.swift).
    var body: some View {
        let ids = session.menuTracks(for: track.id)
        let many = ids.count > 1
        Text(many ? "\(ids.count) Tracks" : track.name)
        Menu {
            Button(many ? "Name \(ids.count) Tracks…" : "Rename…") { session.renameTrackRequest = track.id }
            Menu("Color") {
                ForEach(TrackColor.allCases, id: \.self) { c in
                    Button(c.rawValue.capitalized) { session.setTracksColor(ids, c) }
                }
            }
            Menu("Icon") {
                Button("Default") { session.setTracksIcon(ids, nil) }
                ForEach(Session.trackIcons, id: \.self) { name in
                    Button { session.setTracksIcon(ids, name) } label: { Label(name, systemImage: name) }
                }
            }
        } label: { Label("Name, Color, and Icon", systemImage: "pencil") }
        Button { session.duplicateTracks(ids, withContent: false) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Button { session.duplicateTracks(ids, withContent: true) } label: { Label("Duplicate with Content", systemImage: "square.on.square") }
        Divider()
        Button { session.createTrackStack(.summing, from: ids) } label: { Label("Create Summing Stack", systemImage: "sum") }
        Button { session.createTrackStack(.folder, from: ids) } label: { Label("Create Folder Stack", systemImage: "folder") }
        if !many && track.isStackMain {
            Button { session.toggleStackCollapsed(track.id) } label: {
                Label(track.stackCollapsed ? "Expand Stack" : "Collapse Stack", systemImage: track.stackCollapsed ? "chevron.down" : "chevron.right")
            }
            Button { session.flattenStack(track.id) } label: { Label("Flatten Stack", systemImage: "square.stack.3d.down.right") }
        }
        Divider()
        Button { session.showPatches(for: track.id) } label: { Label("Show Patches", systemImage: "square.grid.2x2") }
        Button { session.savePatchTracksRequest = ids } label: { Label("Save Patch", systemImage: "square.and.arrow.down") }
            .disabled(!ids.contains { session.project.track($0)?.canHostPlugins == true })
        Divider()
        // DAWBREAKER's own track items (kept from the earlier menu).
        Menu {
            Button("Audio Track") { session.addTrack(kind: .audio) }
            Button("Software Instrument") { session.addSoftwareInstrumentTrack() }
            Button("Aux") { session.addSendBus() }
        } label: { Label("New Track", systemImage: "plus") }
        Menu {
            ForEach(Session.HeaderButton.allCases, id: \.self) { b in
                Toggle(b.rawValue, isOn: Binding(get: { session.headerButtons.contains(b) }, set: { _ in session.toggleHeaderButton(b) }))
            }
        } label: { Label("Configure Track Header", systemImage: "switch.2") }
        if !many && (track.kind == .audio || track.kind == .midi) {
            Button { session.toggleFreeze(track.id) } label: {
                Label(track.frozenClipID != nil ? "Unfreeze" : "Freeze", systemImage: "snowflake")
            }
        }
        Divider()
        Button(role: .destructive) { session.deleteTracks(ids) } label: { Label("Delete", systemImage: "trash") }
        Button(role: .destructive) { session.deleteUnusedTracks() } label: { Label("Delete Unused Tracks", systemImage: "trash.slash") }
    }
}

/// Empty space in the arrangement: Create Track, Paste, Insert Silence, Delete Section.
private struct ArrangementMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let trackID: UUID?
    @EnvironmentObject var session: Session

    /// The bar that was right-clicked (pointer), else the playhead (a touch long-press).
    private var beat: Double { session.arrangeMenuBeat ?? session.playheadBeats }
    private var onAudioTrack: Bool { trackID.flatMap { session.project.track($0) }?.kind == .audio }

    var body: some View {
        // Logic's empty-area menu: create regions, select.
        Group {
            Button { session.createMidiRegion(trackID: trackID, atBeat: beat) } label: { Label("Create MIDI Region", systemImage: "pianokeys") }
                .disabled(onAudioTrack)
            Button { session.createPatternRegion(trackID: trackID, atBeat: beat) } label: { Label("Create Pattern Region", systemImage: "square.grid.4x3.fill") }
                .disabled(onAudioTrack)
            Menu {
                ForEach(Session.SessionPlayerStyle.allCases, id: \.self) { style in
                    Button(style.rawValue) { session.createSessionPlayerRegion(trackID: trackID, atBeat: beat, style: style) }
                }
            } label: { Label("Create Session Player Region", systemImage: "person.wave.2") }
                .disabled(onAudioTrack)
            Divider()
            Button { session.selectAllRegions(insideCycle: false) } label: { Label("Select All", systemImage: "checkmark.rectangle.stack") }
            Button { session.selectAllRegions(insideCycle: true) } label: { Label("Select All Inside Cycle", systemImage: "repeat") }
        }
        Group {
            Divider()
            Menu {
                Button("Audio Track") { session.addTrack(kind: .audio) }
                Button("Software Instrument") { session.addSoftwareInstrumentTrack() }
                Button("Aux") { session.addSendBus() }
            } label: { Label("Create Track", systemImage: "plus") }
            Button { session.pasteRegion(onTrack: trackID, atBeat: session.playheadBeats) } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                .disabled(session.regionClipboard == nil)
            Divider()
            let section = session.editSection
            Button { session.insertSilence() } label: { Label("Insert Silence", systemImage: "arrow.right.to.line") }
                .disabled(section == nil)
            Button(role: .destructive) { session.deleteSection() } label: { Label("Delete Section", systemImage: "arrow.left.to.line") }
                .disabled(section == nil)
            if section == nil {
                Text("Select a section with the Marquee, or set the Cycle")
            }
            if session.tracksMarquee != nil {
                Divider()
                Button("Clear Marquee Selection") { session.tracksMarquee = nil }
            }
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

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onReceive(clock.position.$value) { t in
                guard session.followArrange, t.playing, session.arrangeFollowPause.following() else { return }
                if let to = Session.followScroll(scroll: session.scrollBeats, visible: visibleBeats, playhead: t.positionBeats) {
                    session.scrollBeats = to
                }
            }
    }
}


/// The divider between the track headers and the lanes. Like Logic for iPad it has no free
/// drag: a tap, or a quick drag right / left, switches the headers between their two fixed
/// sizes (wide and narrow).
private struct HeaderWidthToggle: View {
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
                    // Switch as soon as the flick is clear, so it feels immediate.
                    guard !handled, abs(g.translation.width) > 12 else { return }
                    handled = true
                    let open = Session.headerExpandedAfterDrag(Double(g.translation.width), wasExpanded: session.headerExpanded)
                    withAnimation(.easeOut(duration: 0.18)) { session.setHeaderExpanded(open) }
                }
                .onEnded { g in
                    defer { handled = false }
                    guard !handled else { return }
                    // A tap (or a drag too small to count): toggle.
                    let open = Session.headerExpandedAfterDrag(Double(g.translation.width), wasExpanded: session.headerExpanded)
                    withAnimation(.easeOut(duration: 0.18)) { session.setHeaderExpanded(open) }
                })
        .accessibilityElement()
        .accessibilityLabel(session.headerExpanded ? "Narrow the track headers" : "Widen the track headers")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { withAnimation(.easeOut(duration: 0.18)) { session.toggleHeaderWidth() } }
    }
}
