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
    var backdropLeading: CGFloat = 0
    let onRename: (Region) -> Void
    @EnvironmentObject var session: Session
    @State private var pencilPreview: (Double, Double)? = nil
    @GestureState private var rangeDragLive = false
    /// Pencil hover (trackpad, mouse, Pencil): the snapped bar where a tap would put a new
    /// one-bar region, drawn faint until the tap.
    @State private var pencilHover: Double? = nil

    /// The beat at `x` (never before the song start: the shaded space before bar 1 is empty).
    private func beat(at x: CGFloat) -> Double { max(0, BeatMap(startBeat: startBeat, pointsPerBeat: pointsPerBeat).beat(at: x)) }

    /// Drag on an empty part of the lane: Pointer draws the drag-select box (selects every
    /// region it touches, on any track); Pencil draws a new region as long as the drag;
    /// Marquee selects a time range (across the tracks the finger passes). The drag reads the
    /// stationary visible editing viewport, even when it moves across a page. The box and
    /// Marquee scroll the lanes only when a real drag reaches an edge (RubberBandDrag).
    private var emptyLaneDrag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(RubberBandDrag.space))
            .updating($rangeDragLive) { _, live, _ in live = true }
            .onChanged { g in
                // Nothing pressed = a trackpad / mouse scroll reaching this drag: no box, no region.
                guard PressDown.isDown || session.activeTool(.tracks) == .pointer else { return }
                let map = session.arrangeScroll.map
                let a = max(0, map.beat(at: g.startLocation.x)), b = max(0, map.beat(at: g.location.x))
                // Keep the admitted range drag even if Command is released before the pointer.
                if session.laneSelect?.kind == .marquee,
                   session.laneSelect?.pressAt == PressDown.downAt, session.laneSelect?.lane == track.id {
                    RubberBandDrag.changed(g, session: session, kind: .marquee, lane: track.id)
                    return
                }
                switch session.activeTool(.tracks) {
                case .pointer:
                    RubberBandDrag.changed(g, session: session, kind: .box, lane: track.id)
                case .pencil:
                    guard RubberBandDrag.mayTap(session) else { pencilPreview = nil; return }
                    let s = session.snapBeat(min(a, b)), e = max(session.snapBeat(max(a, b)), s + session.arrangementSnapBeats)
                    pencilPreview = (s, e)
                case .marquee:
                    RubberBandDrag.changed(g, session: session, kind: .marquee, lane: track.id)
                default: break
                }
            }
            .onEnded { g in
                if session.laneSelect?.kind == .marquee {
                    RubberBandDrag.finishMarquee(session, lane: track.id, at: g.location)
                } else { RubberBandDrag.ended(session, lane: track.id, at: g.location) }
                if let p = pencilPreview, RubberBandDrag.mayTap(session) {
                    session.addEmptyRegion(trackID: track.id, startBeat: p.0, lengthBeats: p.1 - p.0)
                }
                pencilPreview = nil
            }
    }

    /// The Marquee band is visual feedback only. A fresh click/drag goes through to the lane
    /// or clip below, rather than intercepting the next Marquee gesture.
    @ViewBuilder private var marqueeOverlay: some View {
        if let m = session.tracksMarquee, m.tracks.contains(track.id), m.end > m.start {
            Rectangle().fill(Hardware.wash(0.16))
                .overlay(Rectangle().strokeBorder(Hardware.wash(0.8), lineWidth: 1))
                .frame(width: CGFloat((m.end - m.start) * pointsPerBeat))
                .offset(x: CGFloat((m.start - startBeat) * pointsPerBeat))
                .allowsHitTesting(false)
        }
    }

    /// The clips drawn: those within a screen's width left or right of what is in view, plus
    /// any clip that is selected or being dragged (its drag must not end if it slides out). The
    /// rest draw nothing, so a horizontal scroll redraws only clips that can be seen.
    private var shownRegions: [Region] {
        // A gesture tick can redraw this lane before its parent supplies a new Track value.
        let regions = session.project.track(track.id)?.regions ?? track.regions
        guard pointsPerBeat > 0, width > 0 else { return regions }
        let span = Double(width) / pointsPerBeat
        let lo = startBeat - span, hi = startBeat + 2 * span
        let picked = session.selectedRegionIDs
        let one = session.selectedRegionID
        let dragged = session.gesture.regionGroupDrag?.ids ?? []
        return regions.filter { r in
            (r.startBeats + r.lengthBeats >= lo && r.startBeats <= hi) || r.id == one || picked.contains(r.id) || dragged.contains(r.id)
        }
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { let _ = LagFinder.hit(.trackLane); gestureBody } }

    private var regionDim: Double { TrackPowerDim.of(session.project.trackIsOff(track.id)) }

    @ViewBuilder private var gestureBody: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(session.isTrackSelected(track.id) ? Hardware.accent.opacity(0.08) : Color.clear)
                .contentShape(Rectangle())
                .gesture(emptyLaneDrag)
                .onChange(of: rangeDragLive) { live in
                    if !live { RubberBandDrag.cancelAbandoned(session, lane: track.id) }
                }
                // Where the pointer is, so the menu's Create … Region lands on the clicked bar.
                .onContinuousHover { phase in
                    if case .active(let p) = phase { session.arrangeMenuBeat = beat(at: p.x) }
                    // Only the snapped start is kept: the ghost moves bar by bar (or grid step
                    // by step), not on every pointer move.
                    let next: Double? = {
                        guard case .active(let p) = phase, session.activeTool(.tracks) == .pencil,
                              track.kind == .midi || track.kind == .audio else { return nil }
                        return session.snapBeat(beat(at: p.x))
                    }()
                    if next != pencilHover { pencilHover = next }
                }
                .dawContextMenu { ArrangementMenu(trackID: track.id) }
                .simultaneousGesture(SpatialTapGesture().onEnded { e in
                    guard RubberBandDrag.mayTap(session) else { return }
                    if session.activeTool(.tracks) == .marquee {
                        session.tapTracksMarquee(atBeat: beat(at: e.location.x))
                        return
                    }
                    session.select(track.id); session.selectedRegionID = nil; session.tracksMarquee = nil
                    // Pencil tap on an empty lane: a new one-bar region there.
                    if session.activeTool(.tracks) == .pencil {
                        session.addEmptyRegion(trackID: track.id, startBeat: beat(at: e.location.x), lengthBeats: session.beatsPerBar)
                    }
                })
            // Track stacks: the stack's colour across its main and subtracks, its name on the
            // main's lane, and (collapsed) where the subtracks' regions are. Decoration only.
            StackLaneBand(track: track, width: width, startBeat: startBeat, pointsPerBeat: pointsPerBeat, backdropLeading: backdropLeading)
                .allowsHitTesting(false)
            // Earliest clip first, so a later clip is drawn (and takes touches) over the one before
            // it: where two clips touch or overlap, the right clip's left grabber is on top and
            // trims the right clip, and the left clip's right grabber still has its own side.
            ForEach(Array(RegionEdge.layered(shownRegions).enumerated()), id: \.element.id) { index, region in
                RegionView(track: track, region: region, startBeat: startBeat, pointsPerBeat: pointsPerBeat, laneWidth: width, cursorDrawOrder: index, onRename: onRename)
                    // A fully covered take can be picked through the region menu's
                    // "Select Overlapping Take" action. Lift that chosen take for
                    // hit-testing so its NEXT drag actually moves it, not the
                    // previously topmost take. No region content or z-order is saved.
                    .zIndex(session.selectedRegionID == region.id ? 1 : 0)
                    // Track On/Off (Model/TrackPower.swift): a switched-off track's regions show dimmed.
                    .opacity(regionDim)
            }
            // A take recording onto this track: its clip grows here as it comes in, audio with its
            // waveform, MIDI with the keys held down (UI/LiveTakeViews.swift). Armed audio lanes
            // watch it until the take's clip is written (a tick after Stop).
            if track.kind == .audio ? track.recordArmed : (session.takeInProgress && track.id == session.selectedChannelID) {
                LiveTakeLane(track: track, startBeat: startBeat, pointsPerBeat: pointsPerBeat, width: width)
                    .allowsHitTesting(false)
            }
            marqueeOverlay
            if pencilPreview == nil, let start = pencilHover, session.activeTool(.tracks) == .pencil {
                RoundedRectangle(cornerRadius: 3).fill(Hardware.accent.opacity(0.12))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Hardware.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    .frame(width: max(4, CGFloat(session.beatsPerBar * pointsPerBeat)))
                    .offset(x: CGFloat((start - startBeat) * pointsPerBeat))
                    .allowsHitTesting(false)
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
        // Library payloads and files from outside the app (MIDI files open Import Tempo / Match
        // Project Tempo here, Model/Session+MIDIFileDrop.swift; sounds land as audio).
        .onDrop(of: FileDrop.types, isTargeted: nil) { providers, location in
            session.takeArrangementDrop(providers, onTrack: track.id, atBeat: session.snapBeat(beat(at: location.x)), point: location, place: .lane)
        }
        .midiFileDropChoice(.lane, track: track.id)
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
    var backdropLeading: CGFloat = 0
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
                    .frame(width: max(1, width - CGFloat(ArrangePage.quantum) - backdropLeading), height: CGFloat(track.laneHeight))
                    .modifier(ArrangePin(scroll: session.arrangeScroll, anchorBeat: startBeat, pageScale: pointsPerBeat))
            }
            .frame(width: width, height: CGFloat(track.laneHeight), alignment: .topLeading)
            .clipped()
        } else if let parent = track.stackParentID, let main = p.tracks.first(where: { $0.id == parent }) {
            Rectangle().fill(main.color.color.opacity(0.07))
                .frame(width: width, height: CGFloat(track.laneHeight))
        }
    }
}

/// Drag-select on the lanes: the Pointer's box on empty lane space (lanes and the space under
/// the last track share it) and the Marquee (on empty space or started on a clip). Held in song
/// terms (Session.laneSelect), so at an edge of the lanes they scroll that way, sideways and up
/// / down, and the box or the Marquee keeps growing under a finger that holds still there
/// (Model/EdgeScroll.swift, UI/EdgeScroller.swift).
enum RubberBandDrag {
    static let space = "tracksLanesViewport"

    /// A scroll gesture can report a late SwiftUI tap after both fingers have lifted. Use
    /// the physical press sequence's persistent multi-touch flag, not merely current fingers.
    private static func singlePress(_ session: Session) -> Bool {
        PressDown.pressedLately && !session.touchScrollActive && !session.touchPinchActive && !PressDown.rollWasMultiTouch
    }

    static func mayTap(_ session: Session) -> Bool {
        // Once a press has become a box or marquee, its simultaneous tap must not select
        // another clip or clear the selection when that same drag lifts.
        guard singlePress(session), session.rubberBandPressAt != PressDown.downAt else { return false }
        // Clear any abandoned previous press before applying the new tap, never afterwards.
        if let old = session.laneSelect, old.pressAt != PressDown.downAt { interrupt(session) }
        return true
    }

    /// A drag step on the stationary editing viewport (not moving page coordinates).
    static func changed(_ g: DragGesture.Value, session: Session, kind: LaneSelect.Kind, lane: UUID?) {
        follow(session, kind: kind, lane: lane, start: g.startLocation, at: g.location)
    }

    /// A single pressed gesture owns the range. A second touch or trackpad scroll interrupts
    /// it once; the next physical press starts fresh even if SwiftUI never delivered onEnded.
    static func follow(_ session: Session, kind: LaneSelect.Kind, lane: UUID?, start: CGPoint, at: CGPoint) {
        guard PressDown.isDown else { return }
        if session.rubberBandPressAt != PressDown.downAt {
            interrupt(session)
            session.rubberBandPressAt = PressDown.downAt
            session.rubberBandCancelled = false
        }
        guard !session.rubberBandCancelled else { return }
        guard singlePress(session) else { interrupt(session); return }

        let box = session.arrangeScroll
        if var s = session.laneSelect {
            guard s.pressAt == PressDown.downAt, s.lane == lane, s.kind == kind else { return }
            s.finger = at
            session.laneSelect = s
        } else {
            box.preservesSelectionViewport = true
            // Restore the exact primary and set even when a new box or marquee replaces them.
            session.rubberBandRestore = (session.selectedRegionIDs, session.selectedRegionID)
            if kind == .marquee { session.beginTracksMarquee() }
            if kind == .box {
                let current = session.selectedRegionIDs.isEmpty ? Set(session.selectedRegionID.map { [$0] } ?? []) : session.selectedRegionIDs
                session.rubberBandBase = (session.shiftHeld || session.trackSelectMode) ? current : []
            }
            session.laneSelect = LaneSelect(kind: kind, lane: lane, start: start, finger: at,
                                            beats: box.beats, y: box.y, pointsPerBeat: box.pointsPerBeat,
                                            pressAt: PressDown.downAt)
        }
        session.arrangeFollowPause.scrolled()
        apply(session)
        guard let s = session.laneSelect else { return }
        EdgeScroller.shared.follow(finger: s.finger, heading: s.heading,
                                   view: CGRect(x: 0, y: 0, width: box.lanesViewWidth, height: box.rowsViewHeight)) { dx, dy in
            scroll(session, dx: dx, dy: dy)
        }
    }

    /// The edge scroll's step: the lanes move only while this actual press owns the box.
    private static func scroll(_ session: Session, dx: Double, dy: Double) {
        guard let s = session.laneSelect, s.pressAt == PressDown.downAt, !session.rubberBandCancelled,
              PressDown.isDown, singlePress(session) else { EdgeScroller.shared.stop(); interrupt(session); return }
        if dx != 0 { session.edgeScrollLanes(dx: dx) }
        if dy != 0 { session.scrollY = session.trackRows.clamped(session.scrollY + dy) }
        apply(session)
    }

    /// Draws the box (and selects what it touches) or sets the Marquee, from where the drag
    /// began to the song point under the finger.
    private static func apply(_ session: Session) {
        guard let s = session.laneSelect else { return }
        let box = session.arrangeScroll
        let end = s.end(beats: box.beats, y: box.y, pointsPerBeat: box.pointsPerBeat)
        switch s.kind {
        case .box:
            session.updateRubberBand(RubberBand(startBeat: s.startBeat, endBeat: end.beat, startY: s.startY, endY: end.y),
                                     keeping: session.rubberBandBase ?? [])
        case .marquee:
            guard let lane = s.lane else { return }
            let top = session.laneLayout().first { $0.track.id == lane }?.top ?? 0
            session.tracksMarquee = session.marqueeRange(from: lane, y: end.y - top, a: s.startBeat, b: end.beat)
        }
    }

    /// Cancel only a live range (not the next selection); restore its exact old selection.
    /// A scrolling gesture may interrupt before SwiftUI sends any other drag callback.
    static func interrupt(_ session: Session, onlyLane: UUID? = nil) {
        guard let active = session.laneSelect, onlyLane == nil || active.lane == onlyLane else { return }
        EdgeScroller.shared.stop()
        if let old = session.rubberBandRestore { session.cancelRubberBand(restoring: old.ids, primary: old.primary) }
        if active.kind == .marquee { session.tracksMarquee = nil }
        session.laneSelect = nil
        session.rubberBandRestore = nil
        session.rubberBandBase = nil
        session.rubberBandCancelled = true
    }

    /// Use the release location, but never reopen a cancelled or different press.
    static func finishMarquee(_ session: Session, lane: UUID, at: CGPoint) {
        guard var active = session.laneSelect, active.kind == .marquee, active.lane == lane,
              active.pressAt == PressDown.downAt else { return }
        guard singlePress(session), !session.rubberBandCancelled else { interrupt(session, onlyLane: lane); return }
        active.finger = at
        session.laneSelect = active
        apply(session)
        ended(session, lane: lane)
    }

    /// GestureState also resets when UIKit cancels without onEnded. Let the normal end
    /// commit first, using the existing clip-drag cancellation grace; a still-owned range
    /// after that is abandoned, not a tap.
    static func cancelAbandoned(_ session: Session, lane: UUID?) {
        guard let active = session.laneSelect, active.lane == lane else { return }
        let pressAt = active.pressAt
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard let live = session.laneSelect, live.pressAt == pressAt, live.lane == lane else { return }
            interrupt(session)
        }
    }

    static func ended(_ session: Session, lane: UUID?, at: CGPoint? = nil) {
        guard var active = session.laneSelect, active.lane == lane, active.pressAt == PressDown.downAt else { return }
        guard singlePress(session), !session.rubberBandCancelled else { interrupt(session); return }
        if let at {
            active.finger = at
            session.laneSelect = active
            apply(session)
        }
        EdgeScroller.shared.stop()
        session.laneSelect = nil
        session.arrangeFollowPause.scrolled()
        session.endRubberBand()
        session.rubberBandRestore = nil
        session.rubberBandBase = nil
        session.rubberBandCancelled = true // finished: late callbacks for this press cannot restart it
    }
}

extension Session {
    /// A drag-select at an edge moves the Tracks area's lanes `dx` points sideways (Follow holds
    /// off while they move). Shared by the lanes' box / Marquee and the automation lanes' box.
    func edgeScrollLanes(dx: Double) {
        arrangeFollowPause.scrolled()
        scrollBeats += dx / arrangeScroll.pointsPerBeat
    }

    /// What an automation lane in the Tracks area scrolls with during its drag-select.
    var tracksAutomationScroll: AutomationLaneScroll {
        AutomationLaneScroll(visibleBeat: { [unowned self] in max(0, self.arrangeScroll.beats) },
                             visibleWidth: { [unowned self] in self.arrangeScroll.lanesViewWidth },
                             scroll: { [unowned self] dx in self.edgeScrollLanes(dx: dx) })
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
