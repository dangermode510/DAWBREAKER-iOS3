// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// How many bars apart the ruler numbers its bars: the smallest power of two that keeps the
/// numbers at least 44 points apart.
enum RulerBars {
    static func step(pointsPerBar: Double) -> Int {
        var step = 1
        while Double(step) * pointsPerBar < 44 && step < 1 << 20 { step *= 2 }
        return step
    }
}

/// Pure layout shared by the painted ruler and its hit regions.
enum CycleRulerGeometry {
    static let baseHeight: CGFloat = 48
    static let punchHeight: CGFloat = 18
    static func cycleHeight(for height: CGFloat) -> CGFloat {
        height >= baseHeight ? 22 : max(0, min(punchHeight, height - 12))
    }
    static func chordHeight(for height: CGFloat) -> CGFloat { height >= baseHeight ? 12 : 0 }
    static func scrubTop(for height: CGFloat) -> CGFloat { cycleHeight(for: height) + chordHeight(for: height) }

    static func visibleBand(x0: CGFloat, x1: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        let from = max(0, min(width, x0)), to = max(0, min(width, x1))
        return CGRect(x: from, y: 0, width: max(0, to - from), height: height)
    }

    /// Thin, full-height end bars, kept inside the real range. The 21pt cycle hit
    /// slop belongs to CycleRange.grab, not to these much narrower visible handles.
    /// Clips reuse this paint and supply their own narrower hit-zone limit at tiny widths.
    static func endBars(x0: CGFloat, x1: CGFloat, width: CGFloat, height: CGFloat,
                        capLimit: CGFloat = 6) -> [CGRect] {
        let w = min(6, min(max(0, capLimit), max(0, (x1 - x0) / 3)))
        guard w > 0, height > 0, width > 0 else { return [] }
        return [x0, x1 - w].filter { $0 + w > 0 && $0 < width }
            .map { CGRect(x: $0, y: 0, width: w, height: height) }
    }

    /// Three fine vertical lines in the middle of each bright end bar.
    static func gripRects(x0: CGFloat, x1: CGFloat, width: CGFloat, height: CGFloat,
                          capLimit: CGFloat = 6) -> [CGRect] {
        endBars(x0: x0, x1: x1, width: width, height: height, capLimit: capLimit).flatMap { gripRects(in: $0) }
    }

    /// The same three lines inside a single cap, including when that cap is drawn
    /// in its own narrow Canvas instead of inside a ruler-wide Canvas.
    static func gripRects(in bar: CGRect) -> [CGRect] {
        let h = min(CGFloat(8), bar.height * 0.4)
        guard h > 0, bar.width > 0 else { return [] }
        let step = bar.width / 4, stroke = min(0.65, step * 0.65)
        return (1...3).map { i in
            CGRect(x: bar.minX + CGFloat(i) * step - stroke / 2,
                   y: bar.minY + (bar.height - h) / 2, width: stroke, height: h)
        }
    }

}

struct RulerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The Tracks area's beat ↔ x mapping (Model/Timeline.swift): the grid, the regions and the
    /// playhead use the same one, so every bar number sits on its bar line at every zoom.
    let map: BeatMap
    let beatsPerBar: Double
    /// The Tracks area's snap: the ticks follow it, as the lanes' grid lines do.
    let snap: SnapValue
    let width: CGFloat
    let loop: TransportState
    let height: CGFloat
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// Live scrub press. The cycle owns a separate topmost hit surface.
    @State private var press: LocatorPress? = nil
    @GestureState private var pressing = false
    @State private var rulerGate = PressGate()
    @State private var markerMenuBeat = 0.0
    @State private var markerMenuID: UUID? = nil
    @State private var chordMenuID: UUID? = nil
    @State private var markerToRename: UUID? = nil
    @State private var markerName = ""
    @State private var showingMarkerRename = false

    /// The bar ruler's own height (bar numbers inside the cycle, beat ticks below).
    static let baseHeight = CycleRulerGeometry.baseHeight
    /// Legacy locator row height shared with the separate punch ruler.
    static var cycleRowHeight: CGFloat { CycleRulerGeometry.punchHeight }
    static func scrubTop(for height: CGFloat) -> CGFloat { CycleRulerGeometry.scrubTop(for: height) }
    /// The ruler column's height: the bar ruler, plus Label Punch's own punch ruler under it
    /// while Label Punch is on (UI/PunchRuler.swift, its own row: nothing drawn over anything).
    static func height(punch: Bool) -> CGFloat { baseHeight + (punch ? PunchRulerView.height : 0) }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let ppb = CGFloat(map.pointsPerBeat)
        let startBeat = map.startBeat
        let cycleH = CycleRulerGeometry.cycleHeight(for: height)
        let chordH = CycleRulerGeometry.chordHeight(for: height)
        let numbersY = Self.scrubTop(for: height)
        let x0 = map.x(loop.loopStartBeats)
        let x1 = map.x(loop.loopEndBeats)
        // Bar numbers every 1, 2, 4, 8, 16… bars (steps when zoomed out: 1, 17, 33…),
        // counted from bar 1 so they never jump as the area scrolls.
        let barStep = RulerBars.step(pointsPerBar: Double(ppb) * beatsPerBar)
        let numbered = map.lines(step: beatsPerBar * Double(barStep), width: width + 40)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Hardware.rulerFill)
            // Before bar 1 (only after a zoom near the song start): shaded, no numbers.
            if startBeat < 0 {
                Rectangle().fill(Color.black.opacity(0.22))
                    .frame(width: max(0, min(width, map.x(0))), height: height)
                    .allowsHitTesting(false)
            }
            // Ticks at the snap's grid (the same lines the lanes draw, Model/Snap.swift SnapGrid), bars
            // full height in the number row, beats taller than finer divisions. Every line is
            // centred on its exact x, as the grid's are.
            Canvas { context, size in drawTicks(context, size, barStep: barStep, numbered: numbered, numbersY: numbersY) }
            .frame(width: width, height: height)
            .allowsHitTesting(false)
            if chordH > 0 { chordRow(cycleH: cycleH, chordH: chordH) }
            // Marker flags share BeatMap with the ruler, clips and playhead. Canvas keeps the
            // full project marker list from creating one SwiftUI view per flag during a pinch.
            Canvas { context, size in drawMarkerFlags(context, size, numbersY: numbersY) }
            .frame(width: width, height: height)
            .allowsHitTesting(false)
            // Cycle bar (yellow band): drag the body to move it, an end to move that
            // locator, an empty stretch to draw a new one; a tap turns Cycle on or off
            // (Model/CycleRuler.swift). CycleRangeDragSurface above the arrangement owns the gesture.
            // Its own small view watching the drag box: a drag step redraws the band alone.
            NumberedCycleLayer(drag: session.loopDrag, map: map, width: width, height: cycleH,
                               transport: loop, beatsPerBar: beatsPerBar,
                               numbered: numbered)
                .allowsHitTesting(false)
        }
        // Exactly the lanes' width, drawn from the left edge. Without the fixed width a cycle or
        // punch band wider than the screen (zoomed in) made the ruler wider than the lanes, and
        // the column centred it: the bar numbers slid half a band off the grid and the clips.
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .overlay(alignment: .topLeading) {
            // A distinct rectangular hit surface; no invisible interactive view spans
            // the painted upper cycle row. The arrangement owns the cycle separately.
            Color.clear
                .frame(width: width, height: max(0, height - cycleH))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($pressing) { _, live, _ in live = true }
                    .onChanged { g in
                        guard rulerGate.admit(g.startLocation) else { return }
                        scrub(g, x0: x0, x1: x1)
                    }
                    .onEnded { g in
                        guard rulerGate.end(g.startLocation), press != nil else { return }
                        endScrub(g)
                    })
                .offset(y: cycleH)
        }
        .dawContextMenu { rulerMenu }
        .onDAWContextMenuOpen { point in
            let beat = max(0, Double(map.beat(at: point.x)))
            markerMenuBeat = min(session.project.songEndBeats, beat)
            markerMenuID = session.project.arrangementMarkers.first { abs(map.x($0.beat) - point.x) <= 7 }?.id
            chordMenuID = point.y >= cycleH && point.y < numbersY
                ? session.project.chordTrack.first { abs(map.x($0.beat) - point.x) <= 8 }?.id : nil
        }
        .alert("Rename Marker", isPresented: $showingMarkerRename) {
            TextField("Marker name", text: $markerName)
            Button("Cancel", role: .cancel) { markerToRename = nil }
            Button("Save") {
                if let id = markerToRename { session.renameArrangementMarker(id, to: markerName) }
                markerToRename = nil
            }
        }
        .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
            if tap.location.y >= numbersY { session.cycleAroundSelection() }
        })
        .onChange(of: pressing) { on in
            if !on {
                rulerGate.reset()
                if press != nil { press = nil; session.endScrub() }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bar ruler")
        .accessibilityValue(loop.loopEnabled ? "Cycle on, bars \(Int(loop.loopStartBeats / beatsPerBar) + 1) to \(Int(loop.loopEndBeats / beatsPerBar) + 1)" : "Cycle off")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { session.toggleLoop() }
        .accessibilityAction(named: "Add Marker at Playhead") { session.addArrangementMarker(at: session.playheadBeats) }
    }

    /// The ruler's context menu: chords, progressions, markers and section moves.
    @ViewBuilder private var rulerMenu: some View {
        if !session.project.chordTrack.isEmpty {
            Menu("Create MIDI from Chord Track") {
                Button("Root around C3") { session.createMIDIFromChordTrack(octave: 3) }
                Button("Root around C4") { session.createMIDIFromChordTrack(octave: 4) }
            }
        }
        Menu("Insert Chord Progression") {
            ForEach(ChordProgression.allCases) { pattern in
                Button(pattern.rawValue) { session.insertChordProgression(pattern, at: markerMenuBeat) }
            }
        }
        if let chordID = chordMenuID, let chord = session.project.chordTrack.first(where: { $0.id == chordID }) {
            chordChoices(at: chord.beat, existing: chordID)
            Button("Remove Chord", role: .destructive) { session.removeChord(chordID) }
        } else if markerMenuID == nil {
            chordChoices(at: markerMenuBeat, existing: nil)
        }
        if let id = markerMenuID, let marker = session.project.arrangementMarkers.first(where: { $0.id == id }) {
            markerMenu(id: id, marker: marker)
        } else {
            Button("Add Marker Here") { session.addArrangementMarker(at: markerMenuBeat) }
                .disabled(markerMenuBeat >= session.project.songEndBeats || session.project.arrangementMarkers.count >= ArrangementMarker.maximumCount)
            if !session.project.arrangementMarkers.isEmpty {
                Menu("Go to Marker") {
                    ForEach(0..<((session.project.arrangementMarkers.count + 15) / 16), id: \.self) { group in
                        Menu("MARKERS \(group * 16 + 1)–\(min((group + 1) * 16, session.project.arrangementMarkers.count))") {
                            ForEach(Array(session.project.arrangementMarkers.dropFirst(group * 16).prefix(16))) { marker in
                                Button(marker.name) { session.locate(beats: marker.beat) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Menu items for the marker under the press: go to, rename, swap, move, remove.
    @ViewBuilder private func markerMenu(id: UUID, marker: ArrangementMarker) -> some View {
        Button("Go to \(marker.name)") { session.locate(beats: marker.beat) }
        Button("Rename Marker…") {
            markerToRename = id; markerName = marker.name; showingMarkerRename = true
        }
        let ordered = session.project.arrangementMarkers.sorted { $0.beat < $1.beat }
        let sourceIndex = ordered.firstIndex { $0.id == id } ?? 0
        let songEnd = session.project.songEndBeats
        let sourceEnd = sourceIndex + 1 < ordered.count ? ordered[sourceIndex + 1].beat : songEnd
        let sourceLength = sourceEnd - marker.beat
        let destinations = Self.swapTargets(ordered, source: id, length: sourceLength, songEnd: songEnd)
        if !destinations.isEmpty {
            Menu("Swap Section With") {
                ForEach(0..<((destinations.count + 15) / 16), id: \.self) { group in
                    Menu("SECTIONS \(group * 16 + 1)–\(min((group + 1) * 16, destinations.count))") {
                        ForEach(Array(destinations.dropFirst(group * 16).prefix(16))) { target in
                            Button("\(target.name) · BAR \(Int(target.beat / beatsPerBar) + 1)") {
                                session.swapArrangementSections(id, with: target.id)
                            }
                        }
                    }
                }
            }
        }
        // Move Section To: before any other section (not its own next one), or to the end.
        let places = Self.moveTargets(ordered, source: id, sourceIndex: sourceIndex)
        if !places.isEmpty || sourceIndex + 1 < ordered.count {
            Menu("Move Section To") {
                ForEach(0..<((places.count + 15) / 16), id: \.self) { group in
                    Menu("BEFORE \(group * 16 + 1)–\(min((group + 1) * 16, places.count))") {
                        ForEach(Array(places.dropFirst(group * 16).prefix(16))) { target in
                            Button("Before \(target.name) · BAR \(Int(target.beat / beatsPerBar) + 1)") {
                                session.moveArrangementSection(id, before: target.id)
                            }
                        }
                    }
                }
                if sourceIndex + 1 < ordered.count {
                    Button("To the End") { session.moveArrangementSection(id, before: nil) }
                }
            }
        }
        Button("Remove Marker", role: .destructive) { session.removeArrangementMarker(id) }
    }

    /// Sections the same length as the source section, which it can swap places with.
    private static func swapTargets(_ ordered: [ArrangementMarker], source: UUID, length: Double, songEnd: Double) -> [ArrangementMarker] {
        guard length > 0 else { return [] }
        var result: [ArrangementMarker] = []
        for (index, target) in ordered.enumerated() where target.id != source {
            let end: Double = index + 1 < ordered.count ? ordered[index + 1].beat : songEnd
            let span: Double = end - target.beat
            if span > 0 && abs(span - length) < 1e-7 { result.append(target) }
        }
        return result
    }

    /// Sections the source can move in front of: any but itself and the one right after it.
    private static func moveTargets(_ ordered: [ArrangementMarker], source: UUID, sourceIndex: Int) -> [ArrangementMarker] {
        var result: [ArrangementMarker] = []
        for (offset, marker) in ordered.enumerated() where marker.id != source && offset != sourceIndex + 1 {
            result.append(marker)
        }
        return result
    }

    /// The global chord guide row under the cycle band.
    @ViewBuilder private func chordRow(cycleH: CGFloat, chordH: CGFloat) -> some View {
        // The global chord guide uses the same beat map as the clips and bar ticks.
        // Only visible names become views; the project holds at most 256 events.
        Rectangle().fill(Hardware.rulerFill.opacity(0.7))
            .frame(width: width, height: chordH).offset(y: cycleH)
            .allowsHitTesting(false)
        ForEach(visibleChords) { chord in
            Text(chord.name(in: session.project.key))
                .font(PrecisionHUD.digits(10))
                .foregroundStyle(Hardware.capBlue)
                .fixedSize()
                .offset(x: map.x(chord.beat) + 3, y: cycleH)
                .allowsHitTesting(false)
        }
    }

    /// Chord events whose name starts on screen.
    private var visibleChords: [ChordTrackEvent] {
        session.project.chordTrack.filter { (event: ChordTrackEvent) -> Bool in
            let x: CGFloat = map.x(event.beat)
            return x >= -40 && x < width
        }
    }

    /// Beat subdivisions in the lower scrub strip, below the numbered cycle row.
    private func drawTicks(_ context: GraphicsContext, _ size: CGSize, barStep: Int, numbered: [Double], numbersY: CGFloat) {
        let lineStep = SnapGrid.drawStep(snap, pointsPerBeat: Double(map.pointsPerBeat), beatsPerBar: beatsPerBar)
        // Numbered bars continue through the strip to the arrangement grid.
        let numberedEvery = Double(barStep)
        // One path per kind of tick, each filled once.
        var bars = Path(), beats = Path(), fine = Path(), numberedTicks = Path()
        for b in map.lines(step: lineStep, width: size.width) {
            let x = map.x(b)
            if BeatMap.lands(b, on: beatsPerBar) {
                let bar = (b / beatsPerBar).rounded()
                if bar.truncatingRemainder(dividingBy: numberedEvery) == 0 { continue }
                bars.addRect(CGRect(x: x - 0.5, y: size.height - 9, width: 1, height: 9))
            } else if BeatMap.lands(b, on: 1) {
                beats.addRect(CGRect(x: x - 0.5, y: size.height - 7, width: 1, height: 7))
            } else {
                fine.addRect(CGRect(x: x - 0.5, y: size.height - 4, width: 1, height: 4))
            }
        }
        context.fill(bars, with: .color(Hardware.textSecondary.opacity(0.6)))
        context.fill(beats, with: .color(Hardware.textSecondary.opacity(0.45)))
        context.fill(fine, with: .color(Hardware.textSecondary.opacity(0.3)))
        for b in numbered {
            numberedTicks.addRect(CGRect(x: map.x(b) - 0.5, y: numbersY, width: 1, height: size.height - numbersY))
        }
        context.fill(numberedTicks, with: .color(Hardware.textSecondary))
    }

    /// One flag per arrangement marker, drawn as a single path.
    private func drawMarkerFlags(_ context: GraphicsContext, _ size: CGSize, numbersY: CGFloat) {
        var flags = Path()
        for marker in session.project.arrangementMarkers {
            let x = map.x(marker.beat)
            guard x >= -6 && x <= size.width + 6 else { continue }
            flags.move(to: CGPoint(x: x - 4, y: numbersY))
            flags.addLine(to: CGPoint(x: x + 4, y: numbersY))
            flags.addLine(to: CGPoint(x: x, y: numbersY + 6))
            flags.closeSubpath()
        }
        context.fill(flags, with: .color(Hardware.capBlue))
    }

    @ViewBuilder private func chordChoices(at beat: Double, existing: UUID?) -> some View {
        Menu(existing == nil ? "Add Chord Here" : "Change Chord") {
            ForEach(0..<12, id: \.self) { root in
                Menu(ChordSpelling.name(root, flats: ChordSpelling.usesFlats(root: session.project.key.root, minor: session.project.key.minor))) {
                    ForEach(0..<3, id: \.self) { level in
                        Menu(["Triads", "Sevenths", "Extended"][level]) {
                            ForEach(ChordShape.all.filter { $0.level == level }, id: \.id) { shape in
                                Button(ChordSpelling.name(root, flats: false) + shape.symbol) {
                                    if let existing { session.changeChord(existing, root: root, shapeID: shape.id) }
                                    else { session.setChord(at: beat, root: root, shapeID: shape.id) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .disabled(beat >= session.project.songEndBeats || (existing == nil && session.project.chordTrack.count >= ChordTrackEvent.maximumCount))
    }

    /// Scrub only. A trackpad scroll is taken back instead of moving the playhead.
    private func scrub(_ g: DragGesture.Value, x0: CGFloat, x1: CGFloat) {
        if press == nil {
            press = LocatorPress(x: Double(g.startLocation.x), x0: Double(x0), x1: Double(x1),
                                 beatAt: { map.beat(at: CGFloat($0)) },
                                 span: LocatorSpan(start: loop.loopStartBeats, end: loop.loopEndBeats),
                                 handMoves: session.arrangeScroll.handMoves, kind: PressDown.rulerKind,
                                 scrollSeen: session.touchScrollActive)
        }
        guard var p = press else { return }
        let distance = Double(hypot(g.translation.width, g.translation.height))
        if p.track(distance: distance, pressed: PressDown.rulerKind, multiTouched: PressDown.multiTouched,
                   scrollActive: session.touchScrollActive, handMoves: session.arrangeScroll.handMoves,
                   watchBeforeMove: true) { session.endScrub() }
        if p != press { press = p }
        guard !p.scroll, p.kind != nil || p.moved else { return }
        clock.wake()
        session.scrubPlayhead(to: map.beat(at: g.location.x))
    }

    private func endScrub(_ g: DragGesture.Value) {
        if let p = press, !p.scroll { session.scrubPlayhead(to: map.beat(at: g.location.x)) }
        press = nil
        session.endScrub()
    }
}

/// The cycle has one fixed, rectangular hit surface placed ABOVE the playhead and other
/// arrangement overlays, exactly over the amber numbered row. Its visual Canvas is
/// deliberately noninteractive; neither the Canvas nor a moving handle owns a drag.
/// All coordinates are in the stationary timeline, including at scroll/zoom boundaries.
struct CycleRangeDragSurface: View {
    let map: BeatMap
    let width: CGFloat
    let height: CGFloat
    let transport: TransportState
    @EnvironmentObject var session: Session
    @State private var press: LocatorPress?
    @State private var hoverEnd = false
    @GestureState private var pressing = false
    @State private var rulerGate = PressGate()

    var body: some View {
        Color.clear
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(PlayheadView.space))
                .updating($pressing) { _, active, transaction in
                    transaction.animation = nil
                    active = true
                }
                .onChanged { g in
                    guard rulerGate.admit(g.startLocation) else { return }
                    step(g)
                }
                .onEnded { g in
                    guard rulerGate.end(g.startLocation), press != nil else { return }
                    end(g)
                })
            .onChange(of: pressing) { on in
                if !on {
                    rulerGate.reset()
                    if press != nil { finish(tap: false) }
                }
            }
            .onContinuousHover { phase in
                var edge = false
                if case .active(let point) = phase {
                    let span = session.loopDrag.shownCycle(transport)
                    let grab = CycleRange.grab(x: Double(point.x), x0: Double(map.x(span.start)),
                                               x1: Double(map.x(span.end)), beatAt: { map.beat(at: CGFloat($0)) },
                                               start: span.start, end: span.end)
                    switch grab { case .start, .end: edge = true; default: break }
                }
                hoverEnd = edge
                if press == nil { ToolCursor.setResizePointer(edge) }
            }
            .onDisappear { rulerGate.reset(); finish(tap: false); ToolCursor.setResizePointer(false) }
            .accessibilityHidden(true) // the ruler exposes Cycle on/off once
    }

    private func step(_ g: DragGesture.Value) {
        let kind = PressDown.rulerKind
        if press == nil {
            let span = session.loopDrag.shownCycle(transport)
            press = LocatorPress(x: Double(g.startLocation.x), x0: Double(map.x(span.start)),
                                 x1: Double(map.x(span.end)), beatAt: { map.beat(at: CGFloat($0)) },
                                 span: span, handMoves: session.arrangeScroll.handMoves,
                                 kind: kind, scrollSeen: scrollSignal(kind))
        }
        guard var p = press else { return }
        let distance = Double(hypot(g.translation.width, g.translation.height))
        // A positively identified single finger is not a stale wheel-scroll flag.
        // A real two-finger press or hand movement still cancels, and a wheel without
        // a physical press can never move the cycle.
        if p.track(distance: distance, pressed: kind, multiTouched: PressDown.multiTouched,
                   scrollActive: scrollSignal(kind ?? p.kind), handMoves: session.arrangeScroll.handMoves) {
            session.restoreLoop(transport)
        }
        if p != press { press = p }
        guard p.moved, !p.scroll else { return }
        if p.holdsEnd { ToolCursor.setResizePointer(true) }
        let r = p.spans(beat: map.beat(at: g.location.x), minLength: session.cycleMinimumBeats,
                        snap: { session.snapBeat($0) })
        // No animation on touch-down or while moving: the shown endpoints are under
        // the finger; only the engine's range is snapped.
        session.setLoopRange(start: r.snapped.start, end: r.snapped.end, commit: false, snapped: true, shown: r.shown)
    }

    private func scrollSignal(_ kind: RulerPress.Kind?) -> Bool {
        session.touchScrollActive && kind != .finger
    }

    private func end(_ g: DragGesture.Value) {
        // Use the final actual pointer location, not the last sampled onChanged value.
        if press != nil { step(g) }
        finish(tap: true)
    }

    private func finish(tap: Bool) {
        guard let p = press else { return }
        press = nil
        ToolCursor.setResizePointer(hoverEnd)
        if p.scroll { session.restoreLoop(transport, commit: true) }
        else if p.moved, let c = session.loopDrag.cycle {
            session.setLoopRange(start: c.start, end: c.end, commit: true, snapped: true)
        } else if tap && !p.moved && !p.scrollSeen { session.toggleLoop() }
    }
}

/// Only the small numbered ruler observes the live cycle drag. The arrangement and lower
/// ticks remain still. Both layers use BeatMap; the selected fill never changes its width
/// to fit a grabber and never creates a false end at a scrolled viewport edge.
private struct NumberedCycleLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let map: BeatMap
    let width: CGFloat
    let height: CGFloat
    let transport: TransportState
    let beatsPerBar: Double
    let numbered: [Double]

    var body: some View {
        let span = drag.shownCycle(transport)
        let on = drag.cycle != nil || transport.loopEnabled
        CycleRulerFace(x0: map.x(span.start), x1: map.x(span.end), map: map,
                       beatsPerBar: beatsPerBar, numbered: numbered, on: on, lit: drag.cycle != nil)
            .frame(width: width, height: height)
            .animation(reduceMotion || drag.cycleShown != nil ? nil : LocatorBandLayer.settle, value: drag.cycleShown != nil)
    }
}

/// A flat full-height selection on the actual bar-number row, with bar lines and
/// readable numbers above the paint. A second clipped ink pass gives dark type
/// on amber without moving text when an edge crosses a numbered bar.
private struct CycleRulerFace: View, Animatable {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var x0: CGFloat
    var x1: CGFloat
    let map: BeatMap
    let beatsPerBar: Double
    let numbered: [Double]
    let on: Bool
    let lit: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x0, x1) }
        set { x0 = newValue.first; x1 = newValue.second }
    }

    var body: some View {
        Canvas { context, size in
            let bounds = CycleRulerGeometry.visibleBand(x0: x0, x1: x1, width: size.width, height: size.height)
            let from = bounds.minX, to = bounds.maxX
            let hasBand = bounds.width > 0
            let band = Path(bounds)
            if hasBand {
                let pigment = paletteWatch.crayon ? CrayonShell.yellow : Hardware.capAmber
                context.fill(band, with: .color(on ? pigment : pigment.opacity(0.23)))
                if paletteWatch.crayon { context.stroke(band, with: .color(CrayonShell.ink.opacity(0.55)), style: StrokeStyle(lineWidth: 1.3, dash: [3, 1, 5])) }
            }
            let font = paletteWatch.crayon ? CrayonShell.lettering(size.height >= 20 ? 12 : 10) : PrecisionHUD.digits(size.height >= 20 ? 12 : 10, .semibold)
            // Numbered divisions use the same beat origin as the clips; no shifted labels.
            var divisions = Path()
            let bars = map.width(beatsPerBar) >= 6 ? map.lines(step: beatsPerBar, width: size.width) : numbered
            for b in bars {
                let x = map.x(b)
                divisions.addRect(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height))
            }
            func ink(_ c: GraphicsContext, color: Color, line: Color) {
                c.fill(divisions, with: .color(line))
                for b in numbered {
                    let label = Text("\(Int((b / beatsPerBar).rounded()) + 1)").font(font).foregroundColor(color)
                    c.draw(label, at: CGPoint(x: map.x(b) + 4, y: 1), anchor: .topLeading)
                }
            }
            if hasBand && on {
                // Separate complementary clips avoid pale antialiased edges under dark type.
                var outside = Path()
                outside.addRect(CGRect(x: 0, y: 0, width: from, height: size.height))
                outside.addRect(CGRect(x: to, y: 0, width: size.width - to, height: size.height))
                var unselected = context
                unselected.clip(to: outside)
                ink(unselected, color: Hardware.textPrimary, line: Hardware.textSecondary.opacity(0.55))
                var selected = context
                selected.clip(to: band)
                ink(selected, color: Color.black.opacity(0.90), line: Color.black.opacity(0.57))
            } else {
                ink(context, color: Hardware.textPrimary, line: Hardware.textSecondary.opacity(0.55))
            }
            if hasBand {
                // Thin bright end bars with the three dark lines centred vertically.
                // Clip to the actual band: no invented endpoint at a viewport edge.
                var caps = Path(), grips = Path()
                for rect in CycleRulerGeometry.endBars(x0: x0, x1: x1, width: size.width, height: size.height) { caps.addRect(rect) }
                for rect in CycleRulerGeometry.gripRects(x0: x0, x1: x1, width: size.width, height: size.height) { grips.addRect(rect) }
                var clipped = context
                clipped.clip(to: band)
                clipped.fill(caps, with: .color(on ? Color(red: 1, green: 0.81, blue: 0.03) : Hardware.capAmber.opacity(0.55)))
                clipped.fill(grips, with: .color(on ? Color.black.opacity(lit ? 1 : 0.80) : Hardware.amberInk))
                // A thin baseline separates the selection from the scrub/beat grid.
                context.fill(Path(CGRect(x: from, y: size.height - 1, width: to - from, height: 1)),
                             with: .color(on ? Color.black.opacity(0.38) : Hardware.capAmber.opacity(0.65)))
            }
        }
    }
}

/// The standalone locator band used by Label Punch (cycle now uses the numbered ruler). Drawn
/// from the live drag box while a drag runs (under the finger, like a measuring tape), else from
/// the project. Only this view follows a drag step, so the band moves on every frame without the
/// ruler's ticks and numbers, or anything in the lanes, being rebuilt. On release it settles
/// onto the snapped range in one short glide (no jump).
struct LocatorBandLayer: View {
    enum Which { case cycle, punch }
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    let which: Which
    let map: BeatMap
    let width: CGFloat
    let height: CGFloat
    let transport: TransportState
    let lit: Bool
    let fill: Color
    /// The cycle's colour while Cycle is off (nil: always `fill`).
    var offFill: Color? = nil

    /// The band's inset from its row's top and bottom (cycle row and punch row alike).
    static let inset: CGFloat = 2
    static func bandHeight(row: CGFloat) -> CGFloat { row - inset * 2 }

    /// How a released band settles onto the snap.
    static let settle = Animation.easeOut(duration: 0.12)

    var body: some View {
        let span = which == .cycle ? drag.shownCycle(transport) : drag.shownPunch(transport)
        let dragging = (which == .cycle ? drag.cycleShown : drag.punchShown) != nil
        let on = which == .punch || drag.cycle != nil || transport.loopEnabled
        RulerBand(x0: map.x(span.start), x1: map.x(span.end), width: width, minWidth: 8,
                  grip: CGFloat(CycleRange.gripWidth), gripShade: lit ? 0.4 : 0.25, corner: 3,
                  height: height, fill: on ? fill : (offFill ?? fill))
            .animation(LocatorBandLayer.settle, value: dragging)
    }
}

/// The locators through the lanes while a band is dragged: a thin line at each end of where it
/// will land (amber for the cycle, red for Label Punch), on the same x as the band's ends (the
/// shared beat ↔ x map). Draws nothing otherwise.
struct LocatorLines: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    let map: BeatMap

    var body: some View {
        Canvas { context, size in
            let w = CGFloat(CycleRange.lineWidth)
            let sets: [(LocatorSpan?, Color)] = [(drag.cycle, Hardware.capAmber.opacity(0.9)), (drag.punch, Hardware.ledRed.opacity(0.9))]
            for (span, color) in sets {
                guard let c = span else { continue }
                for b in [c.start, c.end] {
                    let x = map.x(b)
                    guard x >= -1 && x <= size.width + 1 else { continue }
                    context.fill(Path(CGRect(x: x - w / 2, y: 0, width: w, height: size.height)), with: .color(color))
                }
            }
        }
    }
}

/// The cycle / punch band in the ruler, drawn only over the part that is on screen (zoomed in
/// close a band can be many screens wide), with its grips at the ends that are in view.
struct RulerBand: View {
    let x0: CGFloat
    let x1: CGFloat
    let width: CGFloat
    let minWidth: CGFloat
    let grip: CGFloat
    let gripShade: Double
    let corner: CGFloat
    let height: CGFloat
    let fill: Color

    var body: some View {
        let right = max(x1, x0 + minWidth)
        let from = max(x0, -corner - 2), to = min(right, width + corner + 2)
        if to > from {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: corner).fill(fill)
                if from == x0 {
                    Rectangle().fill(Hardware.shade(gripShade)).frame(width: min(grip, to - from), height: height)
                }
                if to == right {
                    Rectangle().fill(Hardware.shade(gripShade)).frame(width: min(grip, to - from), height: height)
                        .offset(x: max(0, to - from - grip))
                }
            }
            .frame(width: to - from, height: height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: corner))
            .offset(x: from)
        }
    }
}

struct GridView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The same mapping as the ruler, the regions and the playhead (Model/Timeline.swift).
    let map: BeatMap
    let beatsPerBar: Double
    /// The Tracks area's snap: the lines are drawn at it (Model/Snap.swift, SnapGrid).
    let snap: SnapValue

    var body: some View {
        let hud = paletteWatch.hud, accent = paletteWatch.accent
        Canvas { context, size in
            // Before bar 1 (only after a zoom near the song start): shaded, no lines.
            if map.startBeat < 0 {
                context.fill(Path(CGRect(x: 0, y: 0, width: max(0, min(size.width, map.x(0))), height: size.height)),
                             with: .color(Color.black.opacity(0.12)))
            }
            // Lines at the snap (Smart: the zoom's grid, finer as you zoom in, down to 1/128
            // beat; a fixed snap: its own value, triplets included); bars strongest, beats medium, finer lines faint. Each line is a whole multiple of
            // the step, centred on its exact x, the same x the ruler's tick has.
            // One path per kind of line, each stroked once (a frame of scrolling draws three
            // strokes, not one per line).
            let step = SnapGrid.drawStep(snap, pointsPerBeat: map.pointsPerBeat, beatsPerBar: beatsPerBar)
            var bars = Path(), beats = Path(), fine = Path()
            for b in map.lines(step: step, width: size.width) {
                let x = map.x(b)
                if BeatMap.lands(b, on: beatsPerBar) { bars.move(to: CGPoint(x: x, y: 0)); bars.addLine(to: CGPoint(x: x, y: size.height)) }
                else if BeatMap.lands(b, on: 1) { beats.move(to: CGPoint(x: x, y: 0)); beats.addLine(to: CGPoint(x: x, y: size.height)) }
                else { fine.move(to: CGPoint(x: x, y: 0)); fine.addLine(to: CGPoint(x: x, y: size.height)) }
            }
            if hud {
                // Precision Dark: HUD hairlines, the bars in the accent.
                context.stroke(fine, with: .color(Color.white.opacity(0.045)), lineWidth: 0.5)
                context.stroke(beats, with: .color(Color.white.opacity(0.09)), lineWidth: 0.5)
                context.stroke(bars, with: .color(accent.opacity(0.3)), lineWidth: 0.5)
            } else {
                context.stroke(fine, with: .color(Hardware.textSecondary.opacity(0.13)), lineWidth: 0.6)
                context.stroke(beats, with: .color(Hardware.textSecondary.opacity(0.28)), lineWidth: 0.6)
                context.stroke(bars, with: .color(Hardware.textSecondary.opacity(0.6)), lineWidth: 1)
            }
        }
    }
}

/// The playhead. Grab the scrub strip in the ruler (or the line itself) and drag: it follows the finger,
/// mouse or trackpad pointer exactly, every frame, with no snapping (a scrub); the
/// ruler's bar-number row scrubs it too. While dragging it is drawn from the drag itself, not
/// from the engine, so it never lags or jumps.
struct PlayheadView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let map: BeatMap
    let width: CGFloat
    let height: CGFloat
    let rulerHeight: CGFloat
    let lanesTop: CGFloat
    var backdropLeading: CGFloat = 0
    var backdropBottom: CGFloat = 0
    @EnvironmentObject var clock: DisplayClock
    @EnvironmentObject var session: Session
    /// Where on the playhead the drag grabbed it (points from the line), so it doesn't jump.
    @State private var grabOffset: CGFloat? = nil
    /// A two-finger trackpad / mouse scroll passing over never scrubs (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()

    /// The coordinate space of the Tracks area's lanes (x from the lanes' left edge). The drag
    /// reads it, not the playhead's own space: the playhead moves with the finger, and reading its
    /// own moving space made every step measure against the last one (the drag skipped about).
    static let space = "tracksTimeline"

    // The line, pentagon and its one-point shadow are persistent layers.
    // Keep just the invisible 28 pt SwiftUI grab target for the established
    // gesture arbitration, at 60 Hz maximum during normal playback.
    var body: some View {
        LayerPlayhead(position: clock.position, scrollBeats: ArrangementBackdropGeometry.drawingMap(map, leading: backdropLeading).startBeat, pointsPerBeat: map.pointsPerBeat,
                      lineWidth: 2, xShift: -1, color: Hardware.textPrimary,
                      head: (color: Hardware.textPrimary, top: 0), arrangeScrub: session.playheadScrub)
            .frame(width: width + backdropLeading, height: height + backdropBottom)
            .offset(x: -backdropLeading)
            .frame(width: width, height: height, alignment: .topLeading)
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                Watching(session.playheadScrub) {
                    TransportReader(clock.playheadPosition) { t in grabBody(engine: t.positionBeats) }
                }
            }
    }

    @ViewBuilder private func grabBody(engine: Double) -> some View {
        let _ = LagFinder.hit(.playhead)
        let beat = session.playheadScrub.shown(engine: engine)
        let x = map.x(beat)
        Color.clear.frame(width: 28, height: height)
        // Takes presses everywhere but the cycle row: a loop point sitting under the playhead (the
        // cycle start after Return, say) is still grabbed by its own drag, never the playhead's.
        .contentShape(PlayheadGrabArea(scrubTop: RulerView.scrubTop(for: rulerHeight), rulerEnd: rulerHeight, lanesTop: lanesTop))
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(PlayheadView.space))
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                let grab = grabOffset ?? (g.startLocation.x - x)
                if grabOffset == nil { grabOffset = grab }
                clock.wake()   // the counter and LCDs follow at full rate while scrubbing
                session.scrubPlayhead(to: ScrubRule.beat(fingerX: g.location.x, grabOffset: grab, map: map))
            }
            .onEnded { g in
                guard pressGate.end(g.startLocation) else { return }
                grabOffset = nil
                session.endScrub()
            })
        .offset(x: x - 14)
        .opacity(x < -1 ? 0 : 1)
        .allowsHitTesting(x >= -1)
    }
}

/// Where the playhead takes presses: the lower scrub strip and the lanes, never the
/// cycle row or the punch ruler, so a loop point under the playhead is still grabbed by its own
/// ruler's drag.
struct PlayheadGrabArea: Shape {
    let scrubTop: CGFloat
    let rulerEnd: CGFloat
    let lanesTop: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addRect(CGRect(x: rect.minX, y: scrubTop, width: rect.width, height: max(0, rulerEnd - scrubTop)))
        p.addRect(CGRect(x: rect.minX, y: lanesTop, width: rect.width, height: max(0, rect.height - lanesTop)))
        return p
    }
}

/// The playhead's grab handle: a pentagon pointing down at the line.
struct PlayheadHead: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 18, y: 0))
        p.addLine(to: CGPoint(x: 18, y: 12)); p.addLine(to: CGPoint(x: 9, y: 20)); p.addLine(to: CGPoint(x: 0, y: 12))
        p.closeSubpath()
        return p
    }
}
