// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RegionView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    private let initialRegion: Region
    let startBeat: Double
    let pointsPerBeat: Double
    /// The lane's width on screen: the notes / waveform are drawn only where the clip is visible.
    let laneWidth: CGFloat
    let cursorDrawOrder: Int
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session
    /// Live edits publish through GestureBox without rebuilding the whole arrangement. Read
    /// the current clip on that tick so its edges, waveform and gain fader follow the gesture.
    private var region: Region { session.project.track(track.id)?.region(initialRegion.id) ?? initialRegion }

    init(track: Track, region: Region, startBeat: Double, pointsPerBeat: Double,
         laneWidth: CGFloat, cursorDrawOrder: Int = 0, onRename: @escaping (Region) -> Void) {
        self.track = track
        initialRegion = region
        self.startBeat = startBeat
        self.pointsPerBeat = pointsPerBeat
        self.laneWidth = laneWidth
        self.cursorDrawOrder = cursorDrawOrder
        self.onRename = onRename
    }
    @State private var dragStartBeat: Double? = nil
    @State private var dragMode: Mode = .none
    /// The drag the first finger started was taken back when a second finger landed (a scroll).
    @State private var takenBack = false
    /// Where that drag began (kept for the take-back bookkeeping).
    @State private var takenBackStart: CGPoint = .zero
    /// True while this region's drag gesture is alive. It drops back to false by itself when the
    /// gesture ends OR is cancelled, so a taken-back drag stays ignored until it is really over,
    /// and a drag cut off without an end never leaves a half-moved clip behind.
    @GestureState private var dragLive = false
    /// Counts drags, so a late clean-up never touches a newer drag.
    @State private var dragSerial = 0
    @State private var dragDY: CGFloat = 0
    /// The view's hand-scroll count when this drag began (ScrollEditRule, Model/Timeline.swift).
    @State private var handMovesAtStart = 0

    private enum Mode { case none, move, copy, trimLeft, trimRight, stretchLeft, stretchRight, scissors, loop, marquee, fadeIn, fadeOut, crossfade, gain }
    /// A clip gain drag: every clip it acts on and its gain when the drag began.
    @State private var gainOrigins: [UUID: (track: UUID, decibels: Double)] = [:]
    /// A crossfade drag: the two clips as they were when it began and where they meet.
    @State private var crossfadePair: (left: Region, right: Region, junction: Double)? = nil
    @State private var dragDX: CGFloat = 0
    /// ⌥-drag of an edge: the clip as it was when the stretch began.
    @State private var stretchOriginal: Region? = nil
    /// Scissors held down: where the cut will land (song beats, already on the snap).
    @State private var cutPreviewBeat: Double? = nil
    /// Dragging one region of a multi-selection: every selected region as it was at the start.
    @State private var group: [UUID: (track: UUID, region: Region)]? = nil
    /// A middle drag (move or copy) in song terms (Model/EdgeScroll.swift › ClipEdgeDrag): the
    /// clip follows the song point under the finger, so past an edge the lanes scroll under a
    /// still finger and the clip stays with it; the drawing also follows the copy key (Shift)
    /// going down or up while the finger keeps still.
    @State private var edgeDrag: ClipEdgeDrag? = nil
    /// The top of this clip's lane, points from the first lane's top (set when a middle drag begins).
    @State private var laneTop: Double = 0
    /// The pointer is over this audio clip (Intelligent Cursor): .fadeIn / .fadeOut = that fade
    /// handle would be pulled, .move = anywhere else on the clip; nil = not hovered.
    @State private var hoverAction: ClipAction? = nil
    /// Independent of the Command latch: enables a stationary key down while the pointer
    /// is already over the lower-left Marquee shortcut. A plain hover never reveals gain.
    @State private var gainHoverZone = false
    @State private var gainRevealed = false
    @State private var gainStartedWithCmd = false
    @State private var sliderDragActive = false
    @Environment(\.gestureShieldLayer) private var shieldLayer

    /// Another selected region is being dragged: how far this one is drawn from where it sits.
    private var follow: CGSize {
        guard dragMode == .none, let g = session.regionGroupDrag, !g.copy, g.ids.contains(region.id) else { return .zero }
        return CGSize(width: g.dx, height: g.dy)
    }

    /// Shift-drag (or ⌥-drag): where this region's copy is drawn (the original stays where it is), or nil.
    private var copyGhost: CGSize? {
        if dragMode == .copy { return CGSize(width: dragDX, height: dragDY) }
        guard let g = session.regionGroupDrag, g.copy, g.ids.contains(region.id) else { return nil }
        return CGSize(width: g.dx, height: g.dy)
    }

    /// The Tracks area's shared beat ↔ x mapping (Model/Timeline.swift): the ruler, the grid and
    /// the playhead put the same beat at the same x.
    private var map: BeatMap { BeatMap(startBeat: startBeat, pointsPerBeat: pointsPerBeat) }
    private var x: CGFloat { map.x(region.startBeats) }
    private var w: CGFloat { max(0.001, map.width(region.lengthBeats)) }
    /// Where the clip's left edge is drawn in the lane (the clip itself, its drag, its group).
    private var drawnX: CGFloat { x + (dragMode == .copy ? 0 : dragDX) + follow.width }
    /// The part of a clip whose left edge is at lane x `left` that is drawn (points from the
    /// clip's left edge): the screen plus a margin each side (ClipSlice, Model/Timeline.swift).
    private func slice(leftAt left: CGFloat) -> (lo: CGFloat, hi: CGFloat) {
        let s = ClipSlice.visible(left: Double(left), width: Double(w), laneWidth: Double(laneWidth))
        return (CGFloat(s.lo), CGFloat(s.hi))
    }
    /// A clip held quiet right now (Pattern Mode, or its sequencer lane playing its steps over it),
    /// drawn dimmed (Model/PlaybackModes.swift).
    private var heldQuiet: Bool { session.project.clipHeldQuiet(region.id, on: track) }
    private var isSelected: Bool { session.selectedRegionID == region.id || session.selectedRegionIDs.contains(region.id) }
    /// Region menu › Color: the region's own color, else the track's.
    /// Settings › App › View › Region Color: Individual (the region's own colour, else the
    /// track's) or As Track Color (always the track's).
    private var tint: Color {
        AppSettings.shared.regionColor == .asTrackColor ? track.color.color : (region.color ?? track.color).color
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { let _ = LagFinder.hit(.clip); gestureBody } }

    /// The clip's name, ⟳ when looped, and ⧉ take/takes on a take folder (audio or MIDI).
    private var regionTitle: String {
        var t = region.name
        if region.looped { t += " ⟳" }
        if region.isAnyTakeFolder { t += "  ⧉ \(region.activeTake + 1)/\(region.takeCount)" }
        return t
    }

    /// Clips have slightly rounded corners (fill, outline, contents, grabbers and fades all
    /// follow the same shape). Very short clips round less, so they never turn into pills.
    static let cornerRadius: CGFloat = 5
    private var corner: CGFloat { min(RegionView.cornerRadius, w / 4) }

    @ViewBuilder private var gestureBody: some View {
        GeometryReader { geo in
            let h = geo.size.height
            // Only the part of the clip on screen (plus a margin) is a view: zoomed in close a
            // clip can be many screens wide, and a rounded clip or a drawing that size went past
            // the GPU's limit and was drawn out of place (clips seemed to slide with the scroll and
            // jump back). Everything below is laid out in the slice: clip x = slice x + lo.
            let sl = slice(leftAt: drawnX)
            let lo = sl.lo, sw = max(1, sl.hi - sl.lo)
            let shape = ClipSliceShape(radius: corner, roundLeft: lo <= 0.5, roundRight: sl.hi >= w - 0.5)
            ZStack(alignment: .topLeading) {
                // Audio and MIDI share the same fully opaque track/region pigment.
                // Quiet regions (including muted bounce sources) alone use the dimmed fill.
                shape
                    .fill(tint.opacity(region.muted || heldQuiet ? 0.16 : 1))
                    .crayonGrain(shape, active: paletteWatch.crayon && !paletteWatch.strongEdges)
                    .overlay(shape.strokeBorder(isSelected ? Hardware.textPrimary : tint.opacity(0.78), lineWidth: isSelected ? 2 : 1))
                content(height: h, lo: lo, width: sw)
                VStack(alignment: .leading, spacing: 0) {
                    // The name's dark edge is a second copy under it, not a blurred shadow: a
                    // shadow cost every clip on screen an extra render pass on each scroll frame.
                    Text(regionTitle)
                        .font(paletteWatch.crayon ? CrayonShell.lettering(12) : .system(size: 12, weight: .medium)).foregroundStyle(Color.white)
                        .lineLimit(1)
                        .background(alignment: .topLeading) {
                            Text(regionTitle)
                                .font(paletteWatch.crayon ? CrayonShell.lettering(12) : .system(size: 12, weight: .medium)).foregroundStyle(Color.black.opacity(0.45))
                                .lineLimit(1).offset(x: 0.5, y: 0.75)
                        }
                    // Key and scale (every clip: audio from its analysis, MIDI from its notes),
                    // plus tempo / pitch on an analysed audio clip.
                    if let tag = session.analysisLabel(for: region, trackID: track.id) {
                        Text(tag).font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.black.opacity(0.85))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.85)))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 4).padding(.top, 2)
                .offset(x: -lo)
                // Start and end grabbers on every clip: drag to resize, ⌥-drag to stretch.
                edgeGrabbers(height: h, lo: lo, width: sw)
                // Top-right handle (shown on the selected region).
                if isSelected {
                    handle.offset(x: w - 10 - corner * 0.3 - lo, y: corner * 0.3)
                }
                // A region-menu job on this clip (Tempo Detect, Pitch Detection, Stem
                // Separation, MIDI Extraction…): its progress bar, inside the region's bottom edge
                // (across the part of the clip on screen).
                if let job = session.regionProgress(for: region) {
                    ClipProgressBar(progress: job, width: sw)
                        .padding(.horizontal, 3).padding(.bottom, 3)
                        .frame(width: sw, height: h, alignment: .bottom)
                } else if let url = session.clipFileURL(for: region) {
                    // Automatic analysis of the clip's file (BPM · KEY, STEMS 40 %).
                    AutoAnalysisBar(url: url, width: sw)
                        .padding(.horizontal, 3).padding(.bottom, 3)
                        .frame(width: sw, height: h, alignment: .bottom)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) { fades(height: h, lo: lo, width: sw) }
            .overlay(alignment: .topLeading) { stripSilenceShade(height: h, lo: lo, width: sw) }
            .overlay(alignment: .topLeading) {
                fadeHandles(lo: lo, height: h)
                    .animation(CursorEngine.shared.options.transitions ? .easeOut(duration: 0.12) : nil, value: hoverAction)
            }
            // Grabbers, fades and the progress bar stay inside the rounded corners.
            .clipShape(shape)
            .overlay(alignment: .topLeading) { cutLine(height: h).offset(x: -lo) }
            // A frozen track plays its render: its regions show dimmed with a snowflake.
            .overlay(alignment: .topTrailing) {
                if track.frozenClipID != nil {
                    Image(systemName: "snowflake").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.9)).padding(4)
                }
            }
            // A referenced clip whose file can't be reached (drive unplugged): OFFLINE, silent.
            .overlay(alignment: .bottomTrailing) { if region.kind == .audio { OfflineClipBadge(clipID: region.audioClipID) } }
            .opacity(track.frozenClipID != nil ? 0.7 : 1)
            .frame(width: sw, height: h)
            // Trackpad / mouse: the pointer shows what a press here does (Intelligent Cursor).
            .cursorEditorTarget(.tracks, level: session.selectedRegionID == region.id ? CursorLevel.object + 1 : CursorLevel.object,
                                order: region.startBeats, tie: cursorDrawOrder) { hover($0, lo: lo, height: h) }
            .onDisappear { CursorEngine.shared.leave("clip." + region.id.uuidString) }
            .onChange(of: isSelected) { selected in if !selected { gainRevealed = false } }
            .onChange(of: session.cmdHeld) { held in
                gainRevealed = held && gainHoverZone && isSelected
                    && session.activeTool(.tracks) == .marquee
                    && session.focusedToolWindow == .tracks && session.tracksMarquee == nil
            }
            .onChange(of: session.focusedToolWindow) { window in
                if window != .tracks { gainRevealed = false }
            }
            .onChange(of: session.tracksMarquee != nil) { hasRange in
                if hasRange { gainRevealed = false }
            }
            // Two-finger tap, right-click or two-finger trackpad click: the region menu. Set
            // before the offset so the menu's area sits where the region is drawn (after it, the
            // area stayed at the lane's left edge and the lane's menu opened instead).
            .dawClipContextMenu { RegionMenu(track: track, region: region, onRename: onRename) }
            // Right-click / Control-click on a region that isn't picked selects it first.
            .onDAWContextMenuOpen { _ in
                if let m = session.tracksMarquee, m.tracks.contains(track.id), m.intersects(region) { return }
                if !isSelected { session.selectTrackForRegion(track.id); session.selectedRegionID = region.id; session.tracksMarquee = nil }
            }
            // Shift-drag copy: an outline of the copy where it will land, the original stays put
            // (a drag preview, takes no touches). Also only its part on screen.
            .overlay(alignment: .topLeading) {
                if let ghost = copyGhost {
                    let gs = slice(leftAt: drawnX + ghost.width)
                    let gShape = ClipSliceShape(radius: corner, roundLeft: gs.lo <= 0.5, roundRight: gs.hi >= w - 0.5)
                    if gs.hi > gs.lo {
                        gShape.fill(tint.opacity(0.45))
                            .overlay(gShape.strokeBorder(Hardware.textPrimary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                            .overlay(alignment: .topLeading) {
                                Label(region.name, systemImage: "plus.square.on.square").font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Hardware.textPrimary).lineLimit(1).padding(.horizontal, 4).padding(.top, 2)
                                    .offset(x: -gs.lo)
                            }
                            .clipped()
                            .frame(width: gs.hi - gs.lo, height: h)
                            .offset(x: ghost.width + gs.lo - lo, y: ghost.height)
                            .allowsHitTesting(false)
                    }
                }
            }
            // Explicit leading placement: a GeometryReader otherwise centers its child
            // when the slice width changes, shifting the waveform and clip together.
            .zIndex(dragDY == 0 && dragDX == 0 && follow == .zero && copyGhost == nil ? 0 : 10)
            .gesture(regionDrag(height: h))
            // A viewport gesture can begin without delivering another clip drag event.
            // Cancel the edit immediately, rather than waiting for the drag to end.
            .onChange(of: pointsPerBeat) { _ in
                if dragMode != .none { takeBackDrag(from: .zero) }
            }
            .onChange(of: session.touchPinchActive) { active in
                if active && dragMode != .none { takeBackDrag(from: .zero) }
            }
            .onChange(of: session.touchScrollActive) { active in
                if active && dragMode != .none { takeBackDrag(from: .zero) }
            }
            // The drag is over (ended or cancelled): anything it left half done is put back, and
            // the next drag starts fresh.
            .onChange(of: dragLive) { live in
                guard !live else { return }
                // A moment later, after the end's own step (which commits and clears dragMode); only
                // if no new drag has begun since.
                let serial = dragSerial
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    guard serial == dragSerial, !dragLive else { return }
                    if dragMode != .none { takeBackDrag(from: .zero) }
                    takenBack = false
                }
            }
            // Shift going down or up mid-drag: the drawing turns into a copy outline or back
            // into a move at once (the drop decides at release, Model/CopyDrag.swift).
            .onReceive(session.copyKey.$held) { _ in
                guard dragMode == .move || dragMode == .copy, edgeDrag != nil else { return }
                followCopyKey()
                applyMiddleDrag()
            }
            .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(TrackLaneView.space)).onEnded { e in
                guard RubberBandDrag.mayTap(session) else { return }
                if session.activeTool(.tracks) == .marquee {
                    session.tapTracksMarquee(atBeat: map.beat(at: e.location.x))
                    return
                }
                if session.activeTool(.tracks) == .eraser {
                    session.deleteRegion(region.id, trackID: track.id)
                    session.selectedRegionIDs.remove(region.id)
                    return
                }
                // Shift-click (or a tap in Select mode) adds the region to the selection or takes it out.
                let adding = (session.shiftHeld || session.trackSelectMode) && session.activeTrackTool == .pointer
                    && session.activeTool(.tracks) == .pointer
                // Select mode keeps the track selection (and its focus) while regions are picked.
                // Clips picked together across tracks pop up no windows.
                // A plain tap leaves just this clip picked, so its track's windows may come.
                if !session.trackSelectMode {
                    session.selectTrackForRegion(track.id, bringWindows: !adding || session.regionPickBringsWindows(region.id, adding: true),
                                                 preserveArrangeViewport: adding)
                }
                if adding {
                    session.toggleRegionInSelection(region.id)
                } else {
                    session.selectRegionForTap(region.id)
                }
                session.tracksMarquee = nil
                // Scissors (⌘ tool, touch tool, or the toolbar's split): cut where clicked. With ⌘
                // held a click on a trim edge stays the edge's (the Intelligent Cursor showed it).
                let onEdge = ClipPointerRule.cmdKeepsEdge(x: Double(e.location.x - x), width: Double(w), cmdHeld: session.cmdHeld)
                if !onEdge, session.activeTool(.tracks) == .scissors || session.activeTrackTool == .split {
                    session.splitRegion(trackID: track.id, atBeat: map.beat(at: e.location.x))
                }
            })
            // Double-click (double-tap) with the Pointer opens the clip in the editor (E's editor).
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { _ in
                guard session.activeTool(.tracks) == .pointer, session.activeTrackTool == .pointer, !session.shiftHeld,
                      !session.trackSelectMode, RubberBandDrag.mayTap(session) else { return }
                session.openClipInEditor(trackID: track.id, regionID: region.id)
            })
            .position(x: drawnX + lo + sw / 2, y: h / 2 + (dragMode == .copy ? 0 : dragDY) + follow.height)
            gainSliderLayer(height: h)

        }
    }

    /// Fade-in / fade-out drawn over an audio region: the faded corner darkened, curve on top.
    @ViewBuilder private func fades(height h: CGFloat, lo: CGFloat, width sw: CGFloat) -> some View {
        if region.kind == .audio, region.fadeInBeats > 0 || region.fadeOutBeats > 0 {
            let fi = CGFloat(region.fadeInBeats * pointsPerBeat), fo = CGFloat(region.fadeOutBeats * pointsPerBeat)
            let full = w
            // A crossfade with the clip on the left (this clip is drawn over it there): its fade-out
            // is drawn here too, so the overlap shows both curves crossing (Model/Crossfades.swift).
            let crossed = fi > 0 && (Crossfade.leftPartner(of: region, in: track.regions).map { Crossfade.length($0, region) > 0 } ?? false)
            // Drawn over the slice on screen only, in clip coordinates moved left by `lo`.
            Canvas { ctx, size in
                ctx.translateBy(x: -lo, y: 0)
                let sz = CGSize(width: full, height: size.height)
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
                    ctx.fill(shade, with: .color(.black.opacity(crossed ? 0.25 : 0.45)))
                    ctx.stroke(curve(from: 0, to: fi, rising: true), with: .color(Hardware.textPrimary), lineWidth: 1.5)
                    if crossed { ctx.stroke(curve(from: 0, to: fi, rising: false), with: .color(Hardware.textPrimary), lineWidth: 1.5) }
                }
                if fo > 0 {
                    let x0 = sz.width - fo
                    var shade = curve(from: x0, to: sz.width, rising: false); shade.addLine(to: CGPoint(x: sz.width, y: 0)); shade.addLine(to: CGPoint(x: x0, y: 0)); shade.closeSubpath()
                    ctx.fill(shade, with: .color(.black.opacity(0.45)))
                    ctx.stroke(curve(from: x0, to: sz.width, rising: false), with: .color(Hardware.textPrimary), lineWidth: 1.5)
                }
            }
            .frame(width: sw, height: h)
            .allowsHitTesting(false)
        }
    }

    /// Strip Silence open on this clip (Ctrl-X): the parts it would cut out, dimmed, with a light
    /// line at each kept part's edges. Drawn over the slice on screen only; takes no touches.
    @ViewBuilder private func stripSilenceShade(height h: CGFloat, lo: CGFloat, width sw: CGFloat) -> some View {
        if let kept = session.stripSilencePreview[region.id] {
            let ppb = CGFloat(pointsPerBeat), full = w
            Canvas { ctx, size in
                ctx.translateBy(x: -lo, y: 0)
                var cut = Path(), edges = Path()
                var from: CGFloat = 0
                for k in kept {
                    let a = CGFloat(k.lowerBound) * ppb, b = CGFloat(k.upperBound) * ppb
                    if a > from { cut.addRect(CGRect(x: from, y: 0, width: a - from, height: size.height)) }
                    edges.addRect(CGRect(x: a, y: 0, width: 1, height: size.height))
                    edges.addRect(CGRect(x: b - 1, y: 0, width: 1, height: size.height))
                    from = max(from, b)
                }
                if full > from { cut.addRect(CGRect(x: from, y: 0, width: full - from, height: size.height)) }
                ctx.fill(cut, with: .color(.black.opacity(0.6)))
                ctx.fill(edges, with: .color(.white.opacity(0.85)))
            }
            .frame(width: sw, height: h)
            .allowsHitTesting(false)
        }
    }

    /// Match the cycle ruler's narrow, flat end bars and three fine vertical grip
    /// lines, tinted to the clip rather than amber. The wider RegionEdge hit zone
    /// remains unchanged; paint never answers a press, including on tiny clips.
    @ViewBuilder private func edgeGrabbers(height h: CGFloat, lo: CGFloat, width sw: CGFloat) -> some View {
        let capLimit = CGFloat(RegionEdge.zone(width: Double(w)))
        let x0 = -lo, x1 = w - lo
        let bars = CycleRulerGeometry.endBars(x0: x0, x1: x1, width: sw, height: h, capLimit: capLimit)
        if !bars.isEmpty {
            let quiet = region.muted || heldQuiet
            let cap = tint.lighter(isSelected ? 0.22 : 0.14).opacity(quiet ? (isSelected ? 0.42 : 0.32) : 1)
            let ink = Color.black.opacity(isSelected ? 1 : 0.80)
            ZStack(alignment: .topLeading) {
                // Only draw each real end that intersects the slice. Each Canvas
                // is the cap's width (at most 6pt), not the full clip or viewport.
                ForEach(bars.indices, id: \.self) { i in
                    let bar = bars[i]
                    Canvas { context, size in
                        let local = CGRect(origin: .zero, size: size)
                        context.fill(Path(local), with: .color(cap))
                        var grips = Path()
                        for rect in CycleRulerGeometry.gripRects(in: local) { grips.addRect(rect) }
                        context.fill(grips, with: .color(ink))
                    }
                    .frame(width: bar.width, height: bar.height)
                    .offset(x: bar.minX)
                }
            }
            .frame(width: sw, height: h, alignment: .topLeading)
            .allowsHitTesting(false)
        }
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

    /// The clip's notes / waveform, drawn over just the part that is on screen (`slice`), laid
    /// out from its own left edge so every note sits on the same beat as the full clip.
    @ViewBuilder private func content(height: CGFloat, lo: CGFloat, width sw: CGFloat) -> some View {
        let s = (from: lo, to: lo + sw)
        if s.to > s.from {
            Group {
                if region.kind == .audio, let buffer = session.engine.playBuffer(for: region) {
                    RegionWaveformView(buffer: buffer, region: region, tempo: session.project.tempo, sampleRate: session.engine.sampleRate, color: tint.lighter(0.45),
                                       markers: session.sliceMarkerBeats(for: region), fullWidth: w, from: s.from)
                } else if region.kind == .midi {
                    if session.takeInProgress, region.id == session.recordRegionID {
                        // Being recorded into: drawn on the rows that include the keys held now.
                        Watching(session.liveTake) {
                            MiniNotesView(region: region, beatsPerBar: session.beatsPerBar, color: tint.lighter(0.55), fullWidth: w, from: s.from,
                                          heldPitches: session.liveTake.midiTrack == track.id ? session.liveTake.held.map(\.pitch) : [])
                        }
                    } else {
                        MiniNotesView(region: region, beatsPerBar: session.beatsPerBar, color: tint.lighter(0.55), fullWidth: w, from: s.from)
                    }
                }
            }
            .frame(width: s.to - s.from, height: height)
        }
    }

    /// Puts the region (and a dragged group) back where the drag found it and clears the drag.
    private func takeBackDrag(from start: CGPoint) {
        session.cancelLiveEdit()
        if case .marquee = dragMode { RubberBandDrag.interrupt(session, onlyLane: track.id) }
        dragMode = .none
        dragStartBeat = nil
        stretchOriginal = nil
        gainOrigins = [:]
        gainStartedWithCmd = false
        if group != nil { session.regionGroupDrag = nil }
        group = nil
        if !session.gesture.liftedLanes.isEmpty { session.gesture.liftedLanes = [] }
        cutPreviewBeat = nil
        dragDY = 0
        dragDX = 0
        takenBack = true
        takenBackStart = start
        endEdgeDrag()
    }

    /// A middle drag follows the copy key: Shift (or ⌥) down makes it a copy (the region goes
    /// back where it was and an outline shows where the copy lands), up makes it a move again.
    private func followCopyKey() {
        guard dragMode == .move || dragMode == .copy else { return }
        let want: Mode = session.copyHeld ? .copy : .move
        guard want != dragMode else { return }
        if dragMode == .move { session.cancelLiveEdit() }   // the live move is taken back
        if group != nil { session.regionGroupDrag = nil }
        dragDX = 0
        dragDY = 0
        dragMode = want
    }

    /// Up / down offset of a dragged clip: snapped into the lane under the finger (tall and short
    /// lanes alike); past the first or last lane it follows the finger.
    private func laneDY(_ now: (beat: Double, laneY: Double, dy: Double)) -> CGFloat {
        CGFloat(session.laneShift(from: track.id, y: now.laneY) ?? now.dy)
    }

    /// A point in this lane's space (`TrackLaneView.space`) as a finger on the lanes' visible part
    /// (points from its top-left corner) at the current scroll.
    private func pageX(_ x: CGFloat) -> CGFloat {
        ArrangementBackdropGeometry.pageX(x, drawingStart: startBeat,
                                          pageStart: session.arrangeScroll.page.value.anchorBeat, pointsPerBeat: pointsPerBeat)
    }
    private func lanesFinger(_ p: CGPoint) -> CGPoint {
        let box = session.arrangeScroll
        return CGPoint(x: Double(pageX(p.x)) - box.page.value.shiftX(beats: box.beats), y: Double(p.y) + laneTop - box.y)
    }

    /// Where a middle drag puts the clip now: its start beat (before the snap), the finger's y in
    /// this lane's space and how far it has gone up / down, the lanes' edge scroll included.
    /// Without a kept grab (never expected) it falls back to the gesture alone.
    private func middleDrag(_ g: DragGesture.Value? = nil) -> (beat: Double, laneY: Double, dy: Double) {
        let from = dragStartBeat ?? region.startBeats
        if let e = edgeDrag {
            let box = session.arrangeScroll
            let m = e.moved(beats: box.beats, y: box.y, pointsPerBeat: box.pointsPerBeat)
            return (from + m.beats, e.startY - laneTop + m.y, m.y)
        }
        guard let g else { return (from, 0, 0) }
        return (from + Double(g.translation.width / CGFloat(pointsPerBeat)), Double(g.location.y), Double(g.translation.height))
    }

    /// A step of a middle drag from the gesture: the finger moves, the clip follows, and at an
    /// edge of the lanes they scroll that way while the clip stays under the finger
    /// (UI/EdgeScroller.swift).
    private func stepMoveOrCopy(_ g: DragGesture.Value) {
        guard var e = edgeDrag else { return applyMiddleDrag(g) }
        e.finger = lanesFinger(g.location)
        edgeDrag = e
        applyMiddleDrag()
        let box = session.arrangeScroll
        EdgeScroller.shared.follow(finger: e.finger, heading: e.heading(beats: box.beats, y: box.y, pointsPerBeat: box.pointsPerBeat),
                                   view: CGRect(x: 0, y: 0, width: box.lanesViewWidth, height: box.rowsViewHeight)) { dx, dy in
            guard edgeDrag != nil, dragMode == .move || dragMode == .copy else { EdgeScroller.shared.stop(); return }
            if dx != 0 { session.edgeScrollLanes(dx: dx) }
            if dy != 0 { session.scrollY = session.trackRows.clamped(session.scrollY + dy) }
            applyMiddleDrag()
        }
    }

    /// One step of a middle drag: the copy's outline goes where it will land (on the snap), or
    /// the region (and the selection with it) moves there.
    private func applyMiddleDrag(_ g: DragGesture.Value? = nil) {
        guard !session.touchPinchActive, !session.touchScrollActive,
              ScrollEditRule.editStands(handMovesAtStart: handMovesAtStart, now: session.arrangeScroll.handMoves) else {
            if dragMode != .none { takeBackDrag(from: .zero) }
            return
        }
        let now = middleDrag(g)
        let target = now.beat
        if dragMode == .copy {
            dragDX = CGFloat((session.dragBeat(target) - region.startBeats) * pointsPerBeat)
            dragDY = laneDY(now)
            if let group { session.regionGroupDrag = RegionGroupDrag(ids: Set(group.keys), dx: dragDX, dy: dragDY, copy: true) }
        } else if dragMode == .move {
            if let group {
                session.moveRegionGroup(group, anchor: region.id, toBeat: target, rows: 0, commit: false)
                session.regionGroupDrag = RegionGroupDrag(ids: Set(group.keys), dx: 0, dy: laneDY(now))
            } else {
                session.moveRegion(region.id, trackID: track.id, toBeat: target, commit: false)
            }
            dragDY = laneDY(now)     // follows the finger up/down to another track, sitting in its lane
        }
    }

    /// The middle drag is over (dropped or taken back): the edge scroll stops with it.
    private func endEdgeDrag() {
        if edgeDrag != nil { EdgeScroller.shared.stop() }
        edgeDrag = nil
    }

    /// Every region gesture reads the lane's own coordinate space (`TrackLaneView.space`, x from
    /// the lane's left edge), never the region's: the region is drawn moved by its offset, and
    /// its position on screen changes with every scroll, zoom, move and trim. Where on the clip a
    /// drag started is the lane x less the clip's x when it started; the beat under the finger
    /// comes straight from the shared map. (Reading the region's own space put the grabbers in
    /// the wrong place as soon as a zoom or scroll moved the clip off the lane's left edge, so
    /// a grab on an edge moved the clip instead of trimming it.)
    /// What decides a press's action on this clip now (the tool, the keys, the fades on screen).
    private var clipContext: ClipPointerContext {
        let sides = crossfadeSides
        return ClipPointerContext(tool: session.activeTool(.tracks), trackTool: session.activeTrackTool, isAudio: region.kind == .audio,
                           optionHeld: session.optionHeld, copyHeld: session.copyHeld,
                           contextual: CursorEngine.shared.options.contextualActive, cmdHeld: session.cmdHeld,
                           fadeInWidth: region.fadeInBeats * pointsPerBeat, fadeOutWidth: region.fadeOutBeats * pointsPerBeat,
                           crossfadeLeft: sides.left, crossfadeRight: sides.right)
    }

    /// Whether an audio clip meets this one at its start / end (only looked for where it matters:
    /// an audio clip with Contextual Tool Switching on).
    private var crossfadeSides: (left: Bool, right: Bool) {
        guard region.kind == .audio, CursorEngine.shared.options.contextualActive else { return (false, false) }
        return (Crossfade.leftPartner(of: region, in: track.regions) != nil, Crossfade.rightPartner(of: region, in: track.regions) != nil)
    }

    /// Trackpad / mouse over the clip: the pointer shows the action a press here takes
    /// (Intelligent Cursor, UI/CursorEngine.swift). `p` is in the slice on screen.
    private func hover(_ phase: HoverPhase, lo: CGFloat, height h: CGFloat) {
        // The audio clip under the pointer: a mouse wheel there sets its gain with the Clip Gain tool.
        if case .active = phase, region.kind == .audio {
            ClipGainWheel.hover(region: region.id, track: track.id, window: .tracks)
        } else {
            ClipGainWheel.leave(region: region.id)
        }
        let engine = CursorEngine.shared
        let source = "clip." + region.id.uuidString
        guard !engine.quiet, case .active(let p) = phase else {
            engine.leaveImmediately(source)
            engine.clearClipHover(region.id)
            if hoverAction != nil { hoverAction = nil }
            if gainHoverZone { gainHoverZone = false }
            return
        }
        let id = region.id, x = Double(p.x + lo), y = Double(p.y), width = Double(w), height = Double(h)
        let view = self
        let resolve: () -> ClipAction = {
            let sticky = engine.clipHover.flatMap { $0.id == id ? $0.action : nil }
            return ClipPointerRule.action(x: x, y: y, width: width, height: height, view.clipContext, pointer: true, sticky: sticky)
        }
        let a = resolve()
        // Record the local hover zone, but only Command + Marquee can reveal the fader here.
        // The latch lasts through this Command hold so the pointer can cross to the fader.
        let inGainZone = region.kind == .audio && x <= min(28, width / 2) && y >= height * 0.5
        if inGainZone != gainHoverZone { gainHoverZone = inGainZone }
        if inGainZone && session.cmdHeld && session.activeTool(.tracks) == .marquee
            && isSelected && session.focusedToolWindow == .tracks
            && session.tracksMarquee == nil && !gainRevealed {
            gainRevealed = true
        }
        engine.setClipHover(id, a)
        engine.claim(source, CursorClaim(kind: a.cursor, level: CursorLevel.object, order: region.startBeats, layer: shieldLayer),
                     again: { resolve().cursor }, live: true)
        // The fade handles show on a hovered audio clip; the one under the pointer lights.
        let hint: ClipAction? = region.kind == .audio && a != .marquee && engine.options.contextualActive
            ? (a.fadeSide != nil ? a : .move) : nil
        if hint != hoverAction { hoverAction = hint }
    }

    /// Only a Command secondary tool may present a new slider. A drag already
    /// underway stays mounted until it commits or cancels even if Command goes up first.
    private func gainSliderVisible(dragging: Bool = false) -> Bool {
        ClipGainSlider.tracksShown(tool: session.activeTool(.tracks), cmdHeld: session.cmdHeld,
                                   isAudio: region.kind == .audio, selected: isSelected,
                                   focused: session.focusedToolWindow == .tracks,
                                   hasRange: session.tracksMarquee != nil, marqueeRevealed: gainRevealed,
                                   dragging: dragging)
    }

    private var allowsGainSliderStart: Bool { gainSliderVisible() }
    private var showsGainSlider: Bool { gainSliderVisible(dragging: sliderDragActive || gainStartedWithCmd) }

    /// The fader has its own hit target above the clip. Only a visible fader follows
    /// fine scrolling when the clip begins offscreen.
    @ViewBuilder private func gainSliderLayer(height: CGFloat) -> some View {
        if showsGainSlider {
            ArrangeLive(scroll: session.arrangeScroll) { live in
                let start = Double(live.x(region.startBeats))
                if let left = ClipGainSlider.left(clipStart: start, clipEnd: Double(live.x(region.endBeats)),
                                                 viewport: session.arrangeScroll.lanesViewWidth) {
                    ClipGainSliderView(track: track, region: region, clipHeight: height,
                                       onDragActive: { sliderDragActive = $0 })
                        .offset(x: x + CGFloat(left - start))
                        // No fading hit target when the modifier is released: the left trim is
                        // immediately exposed. The existing captured slider drag can finish.
                        .allowsHitTesting(allowsGainSliderStart || sliderDragActive)
                        .transition(.identity)
                }
            }
        }
    }

    /// The handles of a hovered audio clip (Contextual Tool Switching): a round handle at each
    /// bottom corner (its fades), and at each top corner another audio clip meets (the
    /// crossfade), each at the end of a fade already drawn; the one a press would pull is lit.
    /// Drawn only while the pointer is over the clip; takes no touches.
    @ViewBuilder private func fadeHandles(lo: CGFloat, height h: CGFloat) -> some View {
        if let a = hoverAction, region.kind == .audio, w >= 24 {
            let width = Double(w)
            let d = CGFloat(ClipPointerRule.handleDiameter), r = d / 2
            // Each dot sits at its fade's real end, anywhere across the clip (where a press catches it).
            let inX = CGFloat(ClipPointerRule.handleCentre(fadeWidth: region.fadeInBeats * pointsPerBeat, width: width, atStart: true))
            let outX = CGFloat(ClipPointerRule.handleCentre(fadeWidth: region.fadeOutBeats * pointsPerBeat, width: width, atStart: false))
            let sides = crossfadeSides
            ZStack(alignment: .topLeading) {
                fadeKey(lit: a == .fadeIn).offset(x: inX - r - lo, y: h - d - 1.5)
                fadeKey(lit: a == .fadeOut).offset(x: outX - r - lo, y: h - d - 1.5)
                if sides.left { fadeKey(lit: a == .crossfadeIn).offset(x: inX - r - lo, y: 1.5) }
                if sides.right { fadeKey(lit: a == .crossfadeOut).offset(x: outX - r - lo, y: 1.5) }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    /// A round fade handle, big enough to aim at with a trackpad; the one a press would pull is lit.
    private func fadeKey(lit: Bool) -> some View {
        Circle()
            .fill(lit ? paletteWatch.accent : Hardware.textPrimary.opacity(0.8))
            .overlay(Circle().strokeBorder(Color.black.opacity(0.55), lineWidth: 1))
            .frame(width: CGFloat(ClipPointerRule.handleDiameter), height: CGFloat(ClipPointerRule.handleDiameter))
    }

    private func regionDrag(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(TrackLaneView.space))
            .updating($dragLive) { _, live, _ in live = true }
            .onChanged { g in
                if dragMode == .none && !takenBack { dragSerial &+= 1 }
                // Two fingers on the screen are a scroll, not a region drag. A drag the first finger
                // already started is taken back (no undo step) the moment the second lands.
                if takenBack { return }
                // A clip drag starts only from a click held down and dragged (trackpad, mouse), a
                // Pencil press, or a finger held a moment first (touch, hold, then drag). A trackpad
                // two-finger scroll (nothing pressed) or a finger swipe is never a move or trim
                // (EditDragRule, Model/Timeline.swift; PressDown, UI/ToolCursor.swift).
                // Nor right after a scroll (its glide, or a scroll that ends with one finger
                // still down), nor once a second finger has touched during this touch.
                let sinceScroll = session.arrangeScroll.secondsSinceHandMove
                if dragMode == .none, !PressDown.clipDragMayStart(sinceHandScroll: sinceScroll) {
                    // Refused because it is (or just was) a scroll: refused for the whole drag, so
                    // it can't turn into a move once the scroll has stopped. (A finger that hasn't
                    // held long enough yet may still hold and drag.)
                    if !PressDown.isDown || PressDown.multiTouched || sinceScroll < EditDragRule.scrollQuietSeconds {
                        takenBack = true
                    }
                    return
                }
                // The view was scrolled or zoomed by hand since this drag began: the drag is that
                // scroll (a trackpad scroll moved the clip along with the view), so it is taken back.
                let viewMoved = dragMode != .none
                    && !ScrollEditRule.editStands(handMovesAtStart: handMovesAtStart, now: session.arrangeScroll.handMoves)
                if viewMoved || session.touchScrollActive || session.touchPinchActive
                    || EditDragRule.takeBack(multiTouched: PressDown.multiTouched, touches: PressDown.count) {
                    // A scroll or pinch (fingers, trackpad or mouse wheel): this drag is never a
                    // move or trim, not even after the scroll stops (momentum, the last finger).
                    takeBackDrag(from: g.startLocation)
                    return
                }
                let beatAtFinger = map.beat(at: g.location.x)
                if dragMode == .none {
                    if session.activeTool(.tracks) == .eraser { takenBack = true; return }
                    handMovesAtStart = session.arrangeScroll.handMoves
                    // Where on the clip the drag began (points from its left edge).
                    let start = CGPoint(x: g.startLocation.x - x, y: g.startLocation.y)
                    // The action is the one the pointer shows here (ClipPointerRule, Model/CursorRules.swift):
                    // Scissors / Split cut, Marquee selects, the Fade tool fades by half, Loop loops;
                    // otherwise the edges trim (⌥ or the Stretch tool: stretch), the top corners of an
                    // audio clip pull its fades (trackpad / mouse, Contextual Tool Switching), the
                    // middle moves (Shift or ⌥: copies).
                    let action = ClipPointerRule.action(x: Double(start.x), y: Double(start.y), width: Double(w), height: Double(height),
                                                        clipContext, pointer: PressDown.kind == .pointer,
                                                        sticky: CursorEngine.shared.stickyClip(region.id))
                    if action == .marquee {
                        // Keep the arrangement's geometry stationary while the range is drawn.
                        dragMode = .marquee
                    } else {
                        session.tracksMarquee = nil
                        session.selectTrackForRegion(track.id, bringWindows: session.regionPickBringsWindows(region.id, adding: false),
                                                     preserveArrangeViewport: session.groupSelection(containing: region.id) != nil)
                        // A drag picks just the hit clip (or keeps an explicit selection it belongs to).
                        session.selectRegionForDirectHit(region.id)
                        dragStartBeat = region.startBeats
                        switch action {
                        case .erase:
                            // Tap only. Never turn an eraser drag into a clip move.
                            takenBack = true
                            return
                        case .scissors:
                            // Hold and slide: the cut line follows the finger on the snap; let go to cut.
                            dragMode = .scissors
                            cutPreviewBeat = session.scissorsBeat(beatAtFinger)
                            return
                        case .marquee: dragMode = .marquee
                        case .fadeIn, .fadeOut:
                            // A fade on a side with a crossfade (the Fade tool, or a finger on the
                            // drawn fade) resizes the crossfade, so the two clips' fades never disagree.
                            if let p = Crossfade.active(region, atStart: action == .fadeIn, in: track.regions) {
                                crossfadePair = (p.left, p.right, Crossfade.junction(p.left, p.right))
                                dragMode = .crossfade
                            } else {
                                dragMode = action == .fadeIn ? .fadeIn : .fadeOut
                            }
                        // Where two audio clips meet: the crossfade they share (Model/Crossfades.swift).
                        case .crossfadeIn, .crossfadeOut:
                            let pair: (Region, Region)? = action == .crossfadeIn
                                ? Crossfade.leftPartner(of: region, in: track.regions).map { ($0, region) }
                                : Crossfade.rightPartner(of: region, in: track.regions).map { (region, $0) }
                            guard let p = pair else { dragMode = action == .crossfadeIn ? .trimLeft : .trimRight; break }
                            crossfadePair = (p.0, p.1, Crossfade.junction(p.0, p.1))
                            dragMode = .crossfade
                        case .loop: dragMode = .loop
                        // The Clip Gain tool: up raises, down lowers, on every
                        // selected audio clip when this one is among them.
                        case .gain:
                            dragMode = .gain
                            gainStartedWithCmd = session.cmdHeld
                            gainOrigins = session.clipGainOrigins(regionID: region.id, trackID: track.id)
                        case .trimLeft: dragMode = .trimLeft
                        case .trimRight: dragMode = .trimRight
                        // Start / end grabbers with ⌥ (or the Stretch tool): a MIDI clip's notes stretch to
                        // fit, and an audio clip is time-stretched (Follow Tempo, pitch kept).
                        case .stretchLeft: dragMode = .stretchLeft; stretchOriginal = region
                        case .stretchRight: dragMode = .stretchRight; stretchOriginal = region
                        // The middle moves; with Shift (or ⌥) down it copies. Let go of Shift before the
                        // drag ends and it is a move again.
                        case .move: dragMode = .move
                        case .copy: dragMode = .copy
                        }
                        // Moves/copies carry the selection. MIDI edge trims carry only other
                        // explicitly selected MIDI clips, preserving their original spacing;
                        // an adjoining/overlapping unselected clip never follows the grabber.
                        if [.move, .copy].contains(dragMode), let ids = session.groupSelection(containing: region.id) {
                            group = session.regionOrigins(ids)
                        } else if [.trimLeft, .trimRight].contains(dragMode) {
                            group = session.midiTrimOrigins(containing: region.id)
                        }
                        // A clip on its way up or down is drawn over every other lane (TracksAreaView).
                        // The grab is kept in song terms, so the lanes can scroll under it at an edge.
                        if [.move, .copy].contains(dragMode) {
                            session.gesture.liftedLanes = Set([track.id]).union(group?.values.map(\.track) ?? [])
                            laneTop = session.laneLayout().first { $0.track.id == track.id }?.top ?? 0
                            let box = session.arrangeScroll
                            edgeDrag = ClipEdgeDrag(finger: lanesFinger(g.startLocation), beats: box.beats, y: box.y,
                                                    pointsPerBeat: box.pointsPerBeat)
                        }
                    }
                }
                if dragMode == .move || dragMode == .copy { followCopyKey() }
                switch dragMode {
                case .copy, .move:
                    stepMoveOrCopy(g)
                case .marquee:
                    // Convert the clip-lane coordinates to the same stationary viewport used
                    // by the empty-lane box. Only the song anchor changes with page/scroll.
                    let top = session.laneLayout().first { $0.track.id == track.id }?.top ?? 0
                    let box = session.arrangeScroll
                    func screen(_ p: CGPoint) -> CGPoint {
                        CGPoint(x: Double(pageX(p.x)) - box.page.value.shiftX(beats: box.beats),
                                y: Double(p.y) + top - box.y)
                    }
                    RubberBandDrag.follow(session, kind: .marquee, lane: track.id,
                                          start: screen(g.startLocation), at: screen(g.location))
                case .crossfade:
                    if let p = crossfadePair {
                        session.setCrossfade(left: p.left, right: p.right, trackID: track.id,
                                             length: Crossfade.dragged(to: session.snapBeat(beatAtFinger), junction: p.junction), commit: false)
                    }
                case .fadeIn:
                    session.setFade(region.id, trackID: track.id, fadeIn: session.snapBeat(beatAtFinger) - region.startBeats, commit: false)
                case .fadeOut:
                    session.setFade(region.id, trackID: track.id, fadeOut: region.endBeats - session.snapBeat(beatAtFinger), commit: false)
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
                case .gain:
                    session.setClipGain(gainOrigins, delta: ClipGain.delta(dy: Double(g.translation.height), fine: session.shiftHeld),
                                        anchor: region.id, commit: false)
                case .none:
                    break
                }
            }
            .onEnded { g in
                let viewMoved = dragMode != .none
                    && !ScrollEditRule.editStands(handMovesAtStart: handMovesAtStart, now: session.arrangeScroll.handMoves)
                if takenBack || viewMoved || session.touchScrollActive || session.touchPinchActive || PressDown.multiTouched {
                    if dragMode != .none { takeBackDrag(from: g.startLocation) }
                    takenBack = false
                    return
                }
                let beatAtFinger = map.beat(at: g.location.x)
                // Release order: Shift still down now = a copy; let go of first = a move.
                if dragMode == .move || dragMode == .copy { followCopyKey() }
                // Where the clip lands: the song point under the finger, the edge scroll included.
                edgeDrag?.finger = lanesFinger(g.location)
                let now = middleDrag(g)
                endEdgeDrag()
                switch dragMode {
                case .move:
                    let target = now.beat
                    let rows = session.laneRows(from: track.id, y: now.laneY)
                    if session.dragEditMode == .spot {
                        // Spot: back where it was; type the exact place (in time only).
                        session.spotAfterDrag(anchor: region.id, trackID: track.id, group: group.map { Array($0.keys) } ?? [], droppedAt: target)
                    } else if let group {
                        session.moveRegionGroup(group, anchor: region.id, toBeat: target, rows: rows, commit: true)
                    } else if rows != 0 {
                        session.moveRegion(region.id, fromTrack: track.id, rows: rows, toBeat: target)
                    } else {
                        session.moveRegion(region.id, trackID: track.id, toBeat: target, commit: true)
                    }
                case .copy:
                    let target = now.beat
                    let rows = session.laneRows(from: track.id, y: now.laneY)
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
                case .crossfade:
                    if let p = crossfadePair {
                        session.setCrossfade(left: p.left, right: p.right, trackID: track.id,
                                             length: Crossfade.dragged(to: session.snapBeat(beatAtFinger), junction: p.junction), commit: true)
                    }
                    crossfadePair = nil
                case .fadeIn:
                    session.setFade(region.id, trackID: track.id, fadeIn: session.snapBeat(beatAtFinger) - region.startBeats, commit: true)
                case .fadeOut:
                    session.setFade(region.id, trackID: track.id, fadeOut: region.endBeats - session.snapBeat(beatAtFinger), commit: true)
                case .marquee:
                    let top = session.laneLayout().first { $0.track.id == track.id }?.top ?? 0
                    let box = session.arrangeScroll
                    RubberBandDrag.finishMarquee(session, lane: track.id,
                        at: CGPoint(x: Double(pageX(g.location.x)) - box.page.value.shiftX(beats: box.beats),
                                    y: Double(g.location.y) + top - box.y))
                case .gain:
                    session.setClipGain(gainOrigins, delta: ClipGain.delta(dy: Double(g.translation.height), fine: session.shiftHeld),
                                        anchor: region.id, commit: true)
                case .none: break
                }
                dragMode = .none
                dragStartBeat = nil
                stretchOriginal = nil
                gainOrigins = [:]
                gainStartedWithCmd = false
                if group != nil { session.regionGroupDrag = nil }
                group = nil
                if !session.gesture.liftedLanes.isEmpty { session.gesture.liftedLanes = [] }
                cutPreviewBeat = nil
                dragDY = 0
                dragDX = 0
            }
    }
}

/// The audio region's waveform, trimmed and looped like the region, sharp at every zoom: one
/// min / max / RMS column per device pixel from the clip's peak cache, single samples (then
/// dots) when zoomed past one sample per pixel (UI/WaveformPainter.swift). A stereo clip whose
/// sides differ splits into a left lane and a right lane once the region is tall enough.
struct RegionWaveformView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.displayScale) private var displayScale
    let buffer: ClipBuffer
    let region: Region
    let tempo: Double
    let sampleRate: Double
    let color: Color
    /// Slice markers (song beats); warped ones are pinned to the grid (Model/FlexTimeEdits.swift).
    var markers: [(beat: Double, warped: Bool)] = []
    /// The whole clip's width and where this drawing starts in it (points): only the part of the
    /// clip on screen is drawn (RegionView.slice). nil: this view is the whole clip.
    var fullWidth: CGFloat? = nil
    var from: CGFloat = 0

    /// Height (points) from which a stereo clip shows its two sides in two lanes.
    static let splitHeight: CGFloat = 56

    @ViewBuilder var body: some View {
        if paletteWatch.crayon {
            SpectralWaveHost(buffer: buffer, sampleRate: sampleRate, mode: .colorMap) { mode, spectrum in
                wave(mode: mode, spectrum: spectrum)
            }
        } else {
            wave(mode: .classic, spectrum: nil)
        }
    }

    private func wave(mode: ClipSpectralMode, spectrum: ClipSpectralData?) -> some View {
        MetalDrawing { size in
            var list = DrawList<Color>()
            let full = fullWidth ?? size.width
            // Slice markers under the waveform: thin lines, amber where Quantize pinned a hit to the grid.
            if region.lengthBeats > 0 {
                var plain = DrawLayer(Color.white.opacity(0.45)), pinned = DrawLayer(Hardware.amber.opacity(0.9))
                for m in markers {
                    let x = CGFloat((m.beat - region.startBeats) / region.lengthBeats) * full - from
                    guard x + from > 0, x + from < full, x >= -1, x <= size.width + 1 else { continue }
                    let line = CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)
                    if m.warped { pinned.rects.append(line) } else { plain.rects.append(line) }
                }
                list.add(plain)
                list.add(pinned)
            }
            guard buffer.frames > 0, size.width > 0, size.height > 0 else { return list }
            // The buffer is at the engine's rate; the song tempo turns beats into its frames.
            let segments = WaveLayout.region(width: Double(size.width), from: Double(from), fullWidth: Double(full),
                                             offsetBeats: region.offsetBeats, lengthBeats: region.lengthBeats, looped: region.looped,
                                             contentFrames: buffer.frames, framesPerBeat: max(sampleRate, 1) * 60 / max(tempo, 1),
                                             loopLengthBeats: region.audioLoopPeriod, loopAnchorBeats: region.audioLoopAnchor)
            let lanes: [WaveLane]
            if buffer.wave.stereo && size.height >= RegionWaveformView.splitHeight {
                let h = size.height / 2
                lanes = [WaveLane(channel: 0, mid: h / 2, half: h / 2 - 1), WaveLane(channel: 1, mid: h * 1.5, half: h / 2 - 1)]
            } else {
                lanes = [WaveLane(channel: -1, mid: size.height / 2, half: size.height / 2 - 2)]
            }
            let px = 1 / max(displayScale, 1)
            for lane in lanes {
                list.fill(CGRect(x: 0, y: lane.mid - px / 2, width: size.width, height: px), color.opacity(0.35))
            }
            // At the clip's gain, as it plays (Model/ClipGain.swift): raised, the wave grows and
            // the red marks show where it now reaches full scale.
            let gain = ClipGain.linear(region.gainDecibels)
            WaveformPainter.add(to: &list, buffer: buffer, segments: segments, lanes: lanes, scale: displayScale, color: color,
                                level: Float(gain), mode: mode, spectrum: spectrum, crayon: paletteWatch.crayon) { _ in CGFloat(gain) }
            return list
        }
        .padding(.top, 12)
    }
}

/// A MIDI region's notes, as thin bars (looped repeats drawn the way the player plays them).
struct MiniNotesView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let region: Region
    let beatsPerBar: Double
    let color: Color
    /// The whole clip's width and where this drawing starts in it (points): only the part of the
    /// clip on screen is drawn (RegionView.slice). nil: this view is the whole clip.
    var fullWidth: CGFloat? = nil
    var from: CGFloat = 0
    /// The clip a take is recording into: the keys still held count for its rows, so its notes
    /// and the held ones (UI/LiveTakeViews.swift) sit on the same rows.
    var heldPitches: [Int] = []

    var body: some View {
        MetalDrawing { size in
            var list = DrawList<Color>()
            // Where the notes play (the region's Quantize / Transpose / Gate Time included).
            let notes = region.playbackNotes
            guard !notes.isEmpty, size.width > 0 else { return list }
            let full = fullWidth ?? size.width
            guard let range = LiveMidiTake.pitchRange(notes.map(\.pitch) + heldPitches) else { return list }
            let lo = range.lo, hi = range.hi
            let rowH = (size.height - 14) / CGFloat(hi - lo)
            let ppb = full / CGFloat(max(region.lengthBeats, 0.001))
            let period = region.looped ? max(region.loopLengthBeats > 0 ? region.loopLengthBeats : region.lengthBeats, Region.minimumLengthBeats) : .infinity
            // Every note on screen in one layer, filled once (one draw for the clip, not one per note).
            var shapes = DrawLayer(color), muted = DrawLayer(color.opacity(0.3))      // muted notes (Ctrl-M in the roll) drawn faint
            var pass = 0.0
            repeat {
                let windowEnd = min(period, region.lengthBeats - pass)
                for n in notes {
                    let start = n.startBeats - region.offsetBeats
                    guard start >= 0, start < windowEnd else { continue }
                    let len = min(n.lengthBeats, windowEnd - start)
                    let rect = CGRect(x: CGFloat(start + pass) * ppb - from, y: 12 + CGFloat(hi - 1 - n.pitch) * rowH,
                                      width: max(1, CGFloat(len) * ppb), height: max(1, rowH - 1))
                    guard rect.maxX >= 0, rect.minX <= size.width else { continue }
                    if n.isMuted { muted.rects.append(rect) } else { shapes.rects.append(rect) }
                }
                if period == .infinity { break }
                pass += period
            } while pass < region.lengthBeats && pass < 10_000
            list.add(shapes)
            list.add(muted)
            return list
        }
    }
}

/// A clip's outline over the part of it on screen: rounded corners at the clip's real ends, square
/// where the slice cuts it (that edge is off screen). Insettable, so outlines stay inside it.
struct ClipSliceShape: InsettableShape {
    var radius: CGFloat
    var roundLeft: Bool
    var roundRight: Bool
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 0, r.height > 0 else { return Path() }
        let rad = max(0, min(radius - inset, r.width / 2, r.height / 2))
        let rl = roundLeft ? rad : 0, rr = roundRight ? rad : 0
        var p = Path()
        p.move(to: CGPoint(x: r.minX + rl, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - rr, y: r.minY))
        if rr > 0 { p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + rr), radius: rr) }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - rr))
        if rr > 0 { p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - rr, y: r.maxY), radius: rr) }
        p.addLine(to: CGPoint(x: r.minX + rl, y: r.maxY))
        if rl > 0 { p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - rl), radius: rl) }
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + rl))
        if rl > 0 { p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + rl, y: r.minY), radius: rl) }
        p.closeSubpath()
        return p
    }

    func inset(by amount: CGFloat) -> ClipSliceShape {
        var s = self
        s.inset += amount
        return s
    }
}
