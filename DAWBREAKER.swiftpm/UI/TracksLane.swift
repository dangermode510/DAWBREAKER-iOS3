// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - One lane with its regions

struct TrackLaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The lane's coordinate space (x from the lane's left edge).
    static let space = "tracksLane"
    let track: Track
    let width: CGFloat
    let startBeat: Double
    let pointsPerBeat: Double
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session
    @State private var pencilPreview: (Double, Double)? = nil
    /// Paint: the stroke on this lane (one region per snap step the finger passes) and where
    /// the finger was last (song beats); nil = no stroke.
    @State private var paintStroke: PaintStroke.RegionPainter? = nil
    @State private var paintLastBeat: Double = 0

    /// The beat at `x` (never before the song start: the shaded space before bar 1 is empty).
    private func beat(at x: CGFloat) -> Double { max(0, BeatMap(startBeat: startBeat, pointsPerBeat: pointsPerBeat).beat(at: x)) }

    /// Drag on an empty part of the lane: Pointer draws the drag-select box (selects every
    /// region it touches, on any track); Pencil draws a new region as long as the drag; Paint
    /// paints a region on every snap step the finger passes;
    /// Marquee selects a time range (across the tracks the finger passes). The drag reads the
    /// lanes' content space: x matches this lane's, y runs down across all the lanes.
    private var emptyLaneDrag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(RubberBandDrag.space))
            .onChanged { g in
                // Nothing pressed = a trackpad / mouse scroll reaching this drag: no box, no region.
                guard PressDown.isDown || session.activeTool(.tracks) == .pointer else { return }
                let a = beat(at: g.startLocation.x), b = beat(at: g.location.x)
                switch session.activeTool(.tracks) {
                case .pointer:
                    RubberBandDrag.changed(g, session: session, startBeat: startBeat, pointsPerBeat: pointsPerBeat)
                case .pencil:
                    let s = session.snapBeat(min(a, b)), e = max(session.snapBeat(max(a, b)), s + session.arrangementSnapBeats)
                    pencilPreview = (s, e)
                case .paint:
                    // Paint: a region on every snap step the finger passes along this lane.
                    if paintStroke == nil {
                        paintStroke = TrackLaneView.regionPainter(track: track, step: session.arrangementSnapBeats)
                        paintLastBeat = a
                    }
                    paintStroke?.paint(from: paintLastBeat, to: b)
                    paintLastBeat = b
                case .marquee:
                    session.tracksMarquee = TrackLaneView.marquee(session: session, from: track.id,
                                                                  y: Double(g.location.y) - (session.laneLayout().first { $0.track.id == track.id }?.top ?? 0),
                                                                  a: a, b: b)
                default: break
                }
            }
            .onEnded { _ in
                RubberBandDrag.ended(session)
                if let p = pencilPreview { session.addEmptyRegion(trackID: track.id, startBeat: p.0, lengthBeats: p.1 - p.0) }
                pencilPreview = nil
                if let stroke = paintStroke { session.paintRegions(trackID: track.id, starts: stroke.starts, lengthBeats: stroke.step) }
                paintStroke = nil
            }
    }

    /// A Paint stroke on `track`'s lane: steps one snap long (never shorter than the shortest
    /// region), skipping where a region already is.
    static func regionPainter(track: Track, step: Double) -> PaintStroke.RegionPainter {
        PaintStroke.RegionPainter(step: max(Region.minimumLengthBeats, step),
                                  existing: track.regions.map { (start: $0.startBeats, end: $0.endBeats) })
    }

    /// A Marquee range from beat `a` to `b`, on the track the drag began on and every track the
    /// finger has passed (rows by the lane height).
    /// `y`: the finger, in points from the top of `trackID`'s lane (negative above it).
    static func marquee(session: Session, from trackID: UUID, y: Double, a: Double, b: Double) -> MarqueeRange {
        let tracks = session.project.arrangeTracks
        let i0 = tracks.firstIndex { $0.id == trackID } ?? 0
        let rows = session.laneRows(from: trackID, y: y)
        let lo = max(0, min(i0, i0 + rows)), hi = min(tracks.count - 1, max(i0, i0 + rows))
        let ids = lo <= hi ? tracks[lo...hi].map(\.id) : [trackID]
        return MarqueeRange(tracks: ids, start: max(0, session.snapBeat(min(a, b))), end: session.snapBeat(max(a, b)))
    }

    /// The Marquee band on this lane: click to play just that section, double-click to split
    /// the regions at its edges.
    @ViewBuilder private var marqueeOverlay: some View {
        if let m = session.tracksMarquee, m.tracks.contains(track.id), m.end > m.start {
            Rectangle().fill(Hardware.wash(0.16))
                .overlay(Rectangle().strokeBorder(Hardware.wash(0.8), lineWidth: 1))
                .frame(width: CGFloat((m.end - m.start) * pointsPerBeat))
                .offset(x: CGFloat((m.start - startBeat) * pointsPerBeat))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { session.isolateMarquee(m) }
                .onTapGesture { session.playRange(m) }
        }
    }

    /// The clips drawn: those within a screen's width left or right of what is in view, plus
    /// any clip that is selected or being dragged (its drag must not end if it slides out). The
    /// rest draw nothing, so a horizontal scroll redraws only clips that can be seen.
    private var shownRegions: [Region] {
        guard pointsPerBeat > 0, width > 0 else { return track.regions }
        let span = Double(width) / pointsPerBeat
        let lo = startBeat - span, hi = startBeat + 2 * span
        let picked = session.selectedRegionIDs
        let one = session.selectedRegionID
        let dragged = session.gesture.regionGroupDrag?.ids ?? []
        return track.regions.filter { r in
            (r.startBeats + r.lengthBeats >= lo && r.startBeats <= hi) || r.id == one || picked.contains(r.id) || dragged.contains(r.id)
        }
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    private var regionDim: Double { TrackPowerDim.of(session.project.trackIsOff(track.id)) }

    @ViewBuilder private var gestureBody: some View {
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
                    // Paint tap: one region one snap step long on the step tapped.
                    if session.activeTool(.tracks) == .paint {
                        var one = TrackLaneView.regionPainter(track: track, step: session.arrangementSnapBeats)
                        one.paint(beat: beat(at: e.location.x))
                        session.paintRegions(trackID: track.id, starts: one.starts, lengthBeats: one.step)
                    }
                })
            // Track stacks: the stack's colour across its main and subtracks, its name on the
            // main's lane, and (collapsed) where the subtracks' regions are. Decoration only.
            StackLaneBand(track: track, width: width, startBeat: startBeat, pointsPerBeat: pointsPerBeat)
                .allowsHitTesting(false)
            // Earliest clip first, so a later clip is drawn (and takes touches) over the one before
            // it: where two clips touch or overlap, the right clip's left grabber is on top and
            // trims the right clip, and the left clip's right grabber still has its own side.
            ForEach(RegionEdge.layered(shownRegions)) { region in
                RegionView(track: track, region: region, startBeat: startBeat, pointsPerBeat: pointsPerBeat, laneWidth: width, onRename: onRename)
                    // Track On/Off (Model/TrackPower.swift): a switched-off track's regions show dimmed.
                    .opacity(regionDim)
            }
            marqueeOverlay
            if let stroke = paintStroke {
                ForEach(stroke.starts, id: \.self) { s in
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: max(4, CGFloat(stroke.step * pointsPerBeat)))
                        .offset(x: CGFloat((s - startBeat) * pointsPerBeat))
                        .allowsHitTesting(false)
                }
            }
            if let pending = pencilPreview {
                RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: max(4, CGFloat((pending.1 - pending.0) * pointsPerBeat)))
                    .offset(x: CGFloat((pending.0 - startBeat) * pointsPerBeat))
                    .allowsHitTesting(false)
            }
        }
        // Top-leading: a band wider than the lane (a Marquee or pencil preview zoomed in close)
        // grows the stack; centred, that pushed every region in the lane off its bar.
        .frame(width: width, alignment: .topLeading)
        // The lane's own space: x from its left edge, the x the shared beat map uses. Every
        // region gesture reads it (RegionView.regionDrag), so grabbers and the beat under the
        // finger are right wherever the clip sits on screen.
        .coordinateSpace(name: TrackLaneView.space)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
        .onDrop(of: [.text, .plainText], isTargeted: nil) { providers, location in
            DragPayload.load(from: providers) { payload in
                session.drop(payload, onTrack: track.id, atBeat: session.snapBeat(beat(at: location.x)))
            }
        }
    }
}

/// A stack's colour on the lanes (Model/TrackStacks.swift): a tinted band with the stack's name
/// on the main's lane, a lighter tint on each subtrack's, and on a collapsed main a bar for
/// every region inside the stack, so it still shows where the music is.
struct StackLaneBand: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let track: Track
    let width: CGFloat
    let startBeat: Double
    let pointsPerBeat: Double
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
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
                // Centred on the screen, not on the lane (the lane is drawn a page wider than the
                // screen and moved by the scroll; the name stays put while it moves).
                Text(track.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(track.color.color)
                    .lineLimit(1)
                    .frame(width: max(1, width - CGFloat(ArrangePage.quantum)), height: CGFloat(track.laneHeight))
                    .modifier(ArrangePin(scroll: session.arrangeScroll, anchorBeat: startBeat))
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
        if session.touchScrollActive || !PressDown.isDown {
            // Two fingers, or a trackpad / mouse scroll (nothing pressed): a scroll, not a selection.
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
struct RubberBandBox: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let startBeat: Double
    let pointsPerBeat: Double
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        if let b = session.rubberBand {
            Rectangle().fill(Hardware.accent.opacity(0.14))
                .overlay(Rectangle().strokeBorder(Hardware.accent, lineWidth: 1))
                .frame(width: max(1, CGFloat((b.highBeat - b.lowBeat) * pointsPerBeat)), height: max(1, CGFloat(b.bottom - b.top)))
                .offset(x: CGFloat((b.lowBeat - startBeat) * pointsPerBeat), y: CGFloat(b.top))
        }
    }
}
