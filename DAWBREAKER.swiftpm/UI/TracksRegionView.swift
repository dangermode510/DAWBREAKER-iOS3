// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RegionView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let region: Region
    let startBeat: Double
    let pointsPerBeat: Double
    /// The lane's width on screen: the notes / waveform are drawn only where the clip is visible.
    let laneWidth: CGFloat
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session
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

    private enum Mode { case none, move, copy, trimLeft, trimRight, stretchLeft, stretchRight, scissors, loop, marquee, fadeIn, fadeOut }
    @State private var dragDX: CGFloat = 0
    /// ⌥-drag of an edge: the clip as it was when the stretch began.
    @State private var stretchOriginal: Region? = nil
    /// Scissors held down: where the cut will land (song beats, already on the snap).
    @State private var cutPreviewBeat: Double? = nil
    /// Dragging one region of a multi-selection: every selected region as it was at the start.
    @State private var group: [UUID: (track: UUID, region: Region)]? = nil
    /// The last step of a middle drag, so the drawing can follow the copy key (Shift) going
    /// down or up while the finger keeps still.
    @State private var lastDrag: DragGesture.Value? = nil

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
    private var w: CGFloat { max(6, map.width(region.lengthBeats)) }
    /// The part of the clip on screen (points from its left edge, with a margin each side). Its
    /// notes / waveform are drawn only there, so zoomed in close (a clip many screens wide) it is
    /// never one giant drawing, which drew out of place past the GPU's size limit
    /// (2026-11-06: clips must stay on their bars at every zoom).
    private var shown: (from: CGFloat, to: CGFloat) {
        let drawnX = x + (dragMode == .copy ? 0 : dragDX) + follow.width
        let margin: CGFloat = 64
        return (max(0, -drawnX - margin), min(w, laneWidth - drawnX + margin))
    }
    private var isSelected: Bool { session.selectedRegionID == region.id || session.selectedRegionIDs.contains(region.id) }
    /// Name and Color › Color: the region's own color, else the track's.
    /// Settings › App › View › Region Color: Individual (the region's own colour, else the
    /// track's) or As Track Color (always the track's).
    private var tint: Color {
        AppSettings.shared.regionColor == .asTrackColor ? track.color.color : (region.color ?? track.color).color
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    /// Clips have slightly rounded corners (fill, outline, contents, grabbers and fades all
    /// follow the same shape). Very short clips round less, so they never turn into pills.
    static let cornerRadius: CGFloat = 5
    private var corner: CGFloat { min(RegionView.cornerRadius, w / 4) }
    private var clipShapeRounded: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    @ViewBuilder private var gestureBody: some View {
        GeometryReader { geo in
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                // One fill and one outline with slightly rounded corners; a faint light edge
                // along the top gives it the shell's soft raised look (no shadow, so it costs
                // nothing extra to draw with hundreds of clips on screen).
                clipShapeRounded
                    .fill(tint.darker(0.12).opacity(region.muted ? 0.3 : 0.92))
                    .overlay(clipShapeRounded.strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center),
                        lineWidth: 1).padding(1))
                    .overlay(clipShapeRounded.strokeBorder(isSelected ? Hardware.textPrimary : tint.darker(0.35), lineWidth: isSelected ? 2 : 1))
                content(height: h)
                    .clipShape(clipShapeRounded)
                VStack(alignment: .leading, spacing: 0) {
                    Text(region.name + (region.looped ? " ⟳" : ""))
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white).shadow(color: .black.opacity(0.5), radius: 1)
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
                    handle.offset(x: w - 10 - corner * 0.3, y: corner * 0.3)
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
            // Grabbers, fades and the progress bar stay inside the rounded corners.
            .clipShape(clipShapeRounded)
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
            // Shift-drag copy: an outline of the copy where it will land, the original stays put
            // (a drag preview, takes no touches).
            .overlay(alignment: .topLeading) {
                if let ghost = copyGhost {
                    clipShapeRounded.fill(tint.opacity(0.45))
                        .overlay(clipShapeRounded.strokeBorder(Hardware.textPrimary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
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
                guard dragMode == .move || dragMode == .copy, let g = lastDrag else { return }
                followCopyKey()
                stepMoveOrCopy(g)
            }
            .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named(TrackLaneView.space)).onEnded { e in
                session.selectTrackForRegion(track.id)
                // Shift-click adds the region to the selection or takes it out.
                if session.shiftDown, session.trackTool == .pointer, session.activeTool(.tracks) == .pointer {
                    session.toggleRegionInSelection(region.id)
                } else {
                    session.selectRegionStack(region.id, trackID: track.id)
                }
                session.tracksMarquee = nil
                // Scissors (⌘ tool, touch tool, or the toolbar's split): cut where clicked.
                if session.activeTool(.tracks) == .scissors || session.trackTool == .split {
                    session.splitRegion(trackID: track.id, atBeat: map.beat(at: e.location.x))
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

    /// The clip's notes / waveform, drawn over just the part that is on screen (`shown`), laid
    /// out from its own left edge so every note sits on the same beat as the full clip.
    @ViewBuilder private func content(height: CGFloat) -> some View {
        let s = shown
        if s.to > s.from {
            Group {
                if region.kind == .audio, let buffer = session.engine.playBuffer(for: region) {
                    RegionWaveformView(buffer: buffer, region: region, tempo: session.project.tempo, sampleRate: session.engine.sampleRate, color: tint.lighter(0.45),
                                       markers: session.sliceMarkerBeats(for: region), fullWidth: w, from: s.from)
                } else if region.kind == .midi {
                    MiniNotesView(region: region, beatsPerBar: session.beatsPerBar, color: tint.lighter(0.55), fullWidth: w, from: s.from)
                }
            }
            .frame(width: s.to - s.from, height: height)
            .padding(.leading, s.from)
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
        if !session.gesture.liftedLanes.isEmpty { session.gesture.liftedLanes = [] }
        cutPreviewBeat = nil
        dragDY = 0
        dragDX = 0
        takenBack = true
        takenBackStart = start
        lastDrag = nil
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

    /// One step of a middle drag: the copy's outline goes where it will land (on the snap), or
    /// the region (and the selection with it) moves there.
    /// Up / down offset of a dragged clip: snapped into the lane under the finger (tall and short
    /// lanes alike); past the first or last lane it follows the finger.
    private func laneDY(_ g: DragGesture.Value) -> CGFloat {
        session.laneShift(from: track.id, y: Double(g.location.y)).map { CGFloat($0) } ?? g.translation.height
    }

    private func stepMoveOrCopy(_ g: DragGesture.Value) {
        let target = (dragStartBeat ?? region.startBeats) + Double(g.translation.width / CGFloat(pointsPerBeat))
        if dragMode == .copy {
            dragDX = CGFloat((session.snapBeat(target) - region.startBeats) * pointsPerBeat)
            dragDY = laneDY(g)
            if let group { session.regionGroupDrag = RegionGroupDrag(ids: Set(group.keys), dx: dragDX, dy: dragDY, copy: true) }
        } else if dragMode == .move {
            if let group {
                session.moveRegionGroup(group, anchor: region.id, toBeat: target, rows: 0, commit: false)
                session.regionGroupDrag = RegionGroupDrag(ids: Set(group.keys), dx: 0, dy: laneDY(g))
            } else {
                session.moveRegion(region.id, trackID: track.id, toBeat: target, commit: false)
            }
            dragDY = laneDY(g)     // follows the finger up/down to another track, sitting in its lane
        }
    }

    /// Every region gesture reads the lane's own coordinate space (`TrackLaneView.space`, x from
    /// the lane's left edge), never the region's: the region is drawn moved by its offset, and
    /// its position on screen changes with every scroll, zoom, move and trim. Where on the clip a
    /// drag started is the lane x less the clip's x when it started; the beat under the finger
    /// comes straight from the shared map. (Reading the region's own space put the grabbers in
    /// the wrong place as soon as a zoom or scroll moved the clip off the lane's left edge, so
    /// a grab on an edge moved the clip instead of trimming it.)
    private func regionDrag(height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(TrackLaneView.space))
            .updating($dragLive) { _, live, _ in live = true }
            .onChanged { g in
                if dragMode == .none && !takenBack { dragSerial &+= 1 }
                // Two fingers on the screen are a scroll, not a region drag. A drag the first finger
                // already started is taken back (no undo step) the moment the second lands.
                if takenBack { return }
                // A trackpad / mouse two-finger scroll reaches this drag too, with nothing pressed:
                // that is a scroll, never a move or trim (PressDown, UI/ToolCursor.swift).
                if dragMode == .none, !PressDown.dragIsEdit(pressed: PressDown.isDown) { return }
                // The view was scrolled or zoomed by hand since this drag began: the drag is that
                // scroll (a trackpad scroll moved the clip along with the view), so it is taken back.
                let viewMoved = dragMode != .none
                    && !ScrollEditRule.editStands(handMovesAtStart: handMovesAtStart, now: session.arrangeScroll.handMoves)
                if viewMoved || session.touchScrollActive || session.touchPinchActive || PressDown.count >= 2 {
                    // A scroll or pinch (fingers, trackpad or mouse wheel): this drag is never a
                    // move or trim, not even after the scroll stops (momentum, the last finger).
                    takeBackDrag(from: g.startLocation)
                    return
                }
                let beatAtFinger = map.beat(at: g.location.x)
                if dragMode == .none {
                    handMovesAtStart = session.arrangeScroll.handMoves
                    session.selectTrackForRegion(track.id)
                    // A drag picks the region (or keeps the selection it is in): a Shift-drag on a
                    // region that isn't picked copies that region, not the old selection with it.
                    // A Shift-click (no drag) still adds it to the selection or takes it out.
                    session.selectRegionStack(region.id, trackID: track.id)
                    dragStartBeat = region.startBeats
                    // Where on the clip the drag began (points from its left edge).
                    let start = CGPoint(x: g.startLocation.x - x, y: g.startLocation.y)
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
                            // The middle moves; with Shift (or ⌥) down it copies. Let go of
                            // Shift before the drag ends and it is a move again.
                            case .middle: dragMode = session.copyHeld ? .copy : .move
                            }
                            if stretch { stretchOriginal = region }
                        }
                    }
                    // Part of a multi-selection: moves, copies and trims carry the others along.
                    // Trims never carry other clips along: a clip's left grabber moves only its own
                    // left edge and its right grabber only its own right edge, even when the clip
                    // next to it is selected too (a clip touching it trimmed with it before).
                    if [.move, .copy].contains(dragMode), let ids = session.groupSelection(containing: region.id) {
                        group = session.regionOrigins(ids)
                    }
                    // A clip on its way up or down is drawn over every other lane (TracksAreaView).
                    if [.move, .copy].contains(dragMode) {
                        session.gesture.liftedLanes = Set([track.id]).union(group?.values.map(\.track) ?? [])
                    }
                }
                if dragMode == .move || dragMode == .copy { followCopyKey(); lastDrag = g }
                switch dragMode {
                case .copy, .move:
                    stepMoveOrCopy(g)
                case .marquee:
                    let a = map.beat(at: g.startLocation.x)
                    session.tracksMarquee = TrackLaneView.marquee(session: session, from: track.id, y: Double(g.location.y),
                                                                  a: a, b: beatAtFinger)
                case .fadeIn:
                    session.setFade(region.id, trackID: track.id, fadeIn: session.snapBeat(beatAtFinger) - region.startBeats, commit: false)
                case .fadeOut:
                    session.setFade(region.id, trackID: track.id, fadeOut: region.endBeats - session.snapBeat(beatAtFinger), commit: false)
                case .trimLeft:
                    session.trimRegion(region.id, trackID: track.id, leftEdgeTo: beatAtFinger, commit: false)
                case .trimRight:
                    session.trimRegion(region.id, trackID: track.id, rightEdgeTo: beatAtFinger, commit: false)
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
                let viewMoved = dragMode != .none
                    && !ScrollEditRule.editStands(handMovesAtStart: handMovesAtStart, now: session.arrangeScroll.handMoves)
                if takenBack || viewMoved || session.touchScrollActive || session.touchPinchActive {
                    if dragMode != .none { takeBackDrag(from: g.startLocation) }
                    takenBack = false
                    return
                }
                let beatAtFinger = map.beat(at: g.location.x)
                // Release order: Shift still down now = a copy; let go of first = a move.
                if dragMode == .move || dragMode == .copy { followCopyKey() }
                lastDrag = nil
                switch dragMode {
                case .move:
                    let target = (dragStartBeat ?? region.startBeats) + Double(g.translation.width / CGFloat(pointsPerBeat))
                    let rows = session.laneRows(from: track.id, y: Double(g.location.y))
                    if let group {
                        session.moveRegionGroup(group, anchor: region.id, toBeat: target, rows: rows, commit: true)
                    } else if rows != 0 {
                        session.moveRegion(region.id, fromTrack: track.id, rows: rows, toBeat: target)
                    } else {
                        session.moveRegion(region.id, trackID: track.id, toBeat: target, commit: true)
                    }
                case .copy:
                    let target = (dragStartBeat ?? region.startBeats) + Double(g.translation.width / CGFloat(pointsPerBeat))
                    let rows = session.laneRows(from: track.id, y: Double(g.location.y))
                    if let group { session.copyRegionGroup(group, anchor: region.id, toBeat: target, rows: rows) }
                    else { session.copyRegion(region.id, fromTrack: track.id, rows: rows, toBeat: target) }
                case .trimLeft:
                    session.trimRegion(region.id, trackID: track.id, leftEdgeTo: beatAtFinger, commit: true)
                case .trimRight:
                    session.trimRegion(region.id, trackID: track.id, rightEdgeTo: beatAtFinger, commit: true)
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
    /// clip on screen is drawn (RegionView.shown). nil: this view is the whole clip.
    var fullWidth: CGFloat? = nil
    var from: CGFloat = 0

    /// Height (points) from which a stereo clip shows its two sides in two lanes.
    static let splitHeight: CGFloat = 56

    var body: some View {
        Canvas { context, size in
            let full = fullWidth ?? size.width
            // Slice markers under the waveform: thin lines, amber where Quantize pinned a hit to the grid.
            if region.lengthBeats > 0 {
                for m in markers {
                    let x = CGFloat((m.beat - region.startBeats) / region.lengthBeats) * full - from
                    guard x + from > 0, x + from < full, x >= -1, x <= size.width + 1 else { continue }
                    context.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)),
                                 with: .color(m.warped ? Hardware.amber.opacity(0.9) : Color.white.opacity(0.45)))
                }
            }
            guard buffer.frames > 0, size.width > 0, size.height > 0 else { return }
            // The buffer is at the engine's rate; the song tempo turns beats into its frames.
            let segments = WaveLayout.region(width: Double(size.width), from: Double(from), fullWidth: Double(full),
                                             offsetBeats: region.offsetBeats, lengthBeats: region.lengthBeats, looped: region.looped,
                                             contentFrames: buffer.frames, framesPerBeat: max(sampleRate, 1) * 60 / max(tempo, 1))
            let lanes: [WaveLane]
            if buffer.wave.stereo && size.height >= RegionWaveformView.splitHeight {
                let h = size.height / 2
                lanes = [WaveLane(channel: 0, mid: h / 2, half: h / 2 - 1), WaveLane(channel: 1, mid: h * 1.5, half: h / 2 - 1)]
            } else {
                lanes = [WaveLane(channel: -1, mid: size.height / 2, half: size.height / 2 - 2)]
            }
            let px = 1 / max(displayScale, 1)
            for lane in lanes {
                context.fill(Path(CGRect(x: 0, y: lane.mid - px / 2, width: size.width, height: px)), with: .color(color.opacity(0.35)))
            }
            WaveformPainter.draw(&context, buffer: buffer, segments: segments, lanes: lanes, scale: displayScale, color: color)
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
    /// clip on screen is drawn (RegionView.shown). nil: this view is the whole clip.
    var fullWidth: CGFloat? = nil
    var from: CGFloat = 0

    var body: some View {
        Canvas { context, size in
            let notes = region.notes
            guard !notes.isEmpty, size.width > 0 else { return }
            let full = fullWidth ?? size.width
            let lo = notes.map(\.pitch).min() ?? 48, hi = max((notes.map(\.pitch).max() ?? 72) + 1, lo + 12)
            let rowH = (size.height - 14) / CGFloat(hi - lo)
            let ppb = full / CGFloat(max(region.lengthBeats, 0.001))
            let period = region.looped ? max(region.loopLengthBeats > 0 ? region.loopLengthBeats : region.lengthBeats, Region.minimumLengthBeats) : .infinity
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
                    context.fill(Path(rect), with: .color(color))
                }
                if period == .infinity { break }
                pass += period
            } while pass < region.lengthBeats && pass < 10_000
        }
    }
}
