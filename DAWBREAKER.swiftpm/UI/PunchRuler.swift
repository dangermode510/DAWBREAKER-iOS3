// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Label Punch's own ruler
//
// While Label Punch is on, a second ruler opens right under the bar ruler (its own row: the
// Tracks area's ruler column grows by `PunchRulerView.height`, the track headers get a matching
// row, nothing is drawn over the cycle or the bar numbers). It uses the same beat ↔ x map as the
// bar ruler, the grid and the regions (Model/Timeline.swift), so its bar lines sit on theirs.
//
//   Band       the punch range is the cycle band in red: the same band, grips and press
//              (Model/CycleRuler.swift › LocatorPress). Drag the band to move both locators
//              (length kept), either end to move that locator, an empty stretch to draw a new
//              range; the grab point is kept, the nearer end wins on a narrow band, the range
//              lands on the arrangement's snap, and the band glides under the finger like a
//              measuring tape, settling onto the snap on release. One undo step per drag. A
//              trackpad scroll or two fingers never move it. A tap changes nothing.
//   Lines      while the band is dragged, red locator lines run down through the lanes where
//              it will land (the cycle's are amber).
//   Run-up     the stretch played before punch in, shaded: with Cycle on, from the cycle start
//              (the wider loop gives the run-up on every lap); with Cycle off, the Run-Up
//              setting (1, 2, 4 or 8 bars; From Playhead shades nothing).
//   Live       while a take runs, the band shows where it is: dim in the run-up, bright while
//              recording, faded once released (playback carries on). Only the band reads the
//              song position, so the ruler's bar lines never redraw per frame.

struct PunchRulerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let map: BeatMap
    let beatsPerBar: Double
    let width: CGFloat
    let transport: TransportState
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    /// The press running on the punch ruler (the same press as the cycle row's).
    @State private var press: LocatorPress? = nil
    /// True while the drag runs; when the system cancels a drag (no onEnded), its reset still
    /// ends the press.
    @GestureState private var pressing = false
    /// The trackpad / mouse pointer is over one of the band's ends (resize pointer, grips lit).
    @State private var hoverEnd = false

    /// The punch ruler's row height.
    static let height: CGFloat = 30
    /// The band's inset from the row's top and bottom (the cycle band's: 2 pt each side).
    static let bandInset: CGFloat = 2
    /// How far from an end a press still grabs it (the cycle's reach).
    static let grabSlop: CGFloat = CGFloat(CycleRange.grabSlop)

    // Only the band, its run-up and the header watch the drag box: a drag step never rebuilds
    // this row's bar lines (or anything in the lanes).
    var body: some View {
        let h = PunchRulerView.height
        let px0 = map.x(transport.punchInBeats)
        let px1 = map.x(transport.punchOutBeats)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Hardware.rail)
            Rectangle().fill(Hardware.ledRed.opacity(0.05))
            // Bar lines, on the same x as the grid's and the bar ruler's.
            Canvas { context, size in
                let barStep = beatsPerBar * Double(RulerBars.step(pointsPerBar: map.pointsPerBeat * beatsPerBar))
                var bars = Path()
                for b in map.lines(step: barStep, width: size.width) {
                    bars.addRect(CGRect(x: map.x(b) - 0.5, y: 0, width: 1, height: size.height))
                }
                context.fill(bars, with: .color(Hardware.textSecondary.opacity(0.22)))
                // The divider from the bar ruler above.
                context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 1)), with: .color(Color.black.opacity(0.35)))
            }
            .frame(width: width, height: h)
            .allowsHitTesting(false)
            PunchRunUpLayer(drag: session.loopDrag, map: map, width: width, height: h,
                            beatsPerBar: beatsPerBar, transport: transport)
                .allowsHitTesting(false)
            // The band: the cycle's band in red, its shade following the take.
            TransportReader(clock.position) { t in
                PunchBand(drag: session.loopDrag, map: map, width: width, height: h - PunchRulerView.bandInset * 2,
                          transport: transport, lit: press?.moved == true || hoverEnd,
                          phase: PunchPhase.of(recording: t.recording, playing: t.playing, position: t.positionBeats,
                                               punchIn: transport.punchInBeats, punchOut: transport.punchOutBeats))
                    .equatable()
            }
            .offset(y: PunchRulerView.bandInset)
            .allowsHitTesting(false)
        }
        .frame(width: width, height: h, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($pressing) { _, live, _ in live = true }
            .onChanged { g in step(g, px0: px0, px1: px1) }
            .onEnded { _ in ended() })
        .onChange(of: pressing) { on in if !on { ended() } }
        // Trackpad / mouse: over an end the pointer turns into the resize pointer and the grips
        // light, as on the cycle band.
        .onContinuousHover { phase in
            var over = false
            if case .active(let p) = phase {
                let g = CycleRange.grab(x: Double(p.x), x0: Double(px0), x1: Double(px1), beatAt: { map.beat(at: CGFloat($0)) },
                                        start: transport.punchInBeats, end: transport.punchOutBeats)
                switch g { case .start, .end: over = true; default: over = false }
            }
            if over != hoverEnd { hoverEnd = over }
            if press == nil { ToolCursor.setRulerResize(over) }
        }
        .onDisappear { ToolCursor.setRulerResize(false) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Punch ruler")
        .accessibilityValue(session.punchLabel)
    }

    /// The band's opacity for the take's phase.
    static func bandOpacity(_ phase: PunchPhase) -> Double {
        switch phase {
        case .idle: return 0.85
        case .runUp: return 0.6
        case .punching: return 1
        case .released: return 0.35
        }
    }

    /// One step of a drag on the punch ruler: the cycle row's press, on the punch range.
    private func step(_ g: DragGesture.Value, px0: CGFloat, px1: CGFloat) {
        if press == nil {
            press = LocatorPress(x: Double(g.startLocation.x), x0: Double(px0), x1: Double(px1),
                                 beatAt: { map.beat(at: CGFloat($0)) },
                                 span: LocatorSpan(start: transport.punchInBeats, end: transport.punchOutBeats),
                                 handMoves: session.arrangeScroll.handMoves, kind: PressDown.rulerKind,
                                 scrollSeen: session.touchScrollActive)
        }
        guard var p = press else { return }
        let distance = Double(hypot(g.translation.width, g.translation.height))
        // A scroll (nothing pressed, two fingers, or the view scrolled under it): the band goes
        // back, once, and stays put for the rest of this press.
        if p.track(distance: distance, pressed: PressDown.rulerKind, multiTouched: PressDown.multiTouched,
                   scrollActive: session.touchScrollActive, handMoves: session.arrangeScroll.handMoves) {
            session.restorePunch()
        }
        if p != press { press = p }
        guard !p.scroll, p.moved else { return }
        if p.holdsEnd { ToolCursor.setRulerResize(true) }
        let r = p.spans(beat: Double(map.beat(at: g.location.x)), minLength: session.cycleMinimumBeats,
                        snap: { session.snapBeat($0) })
        session.setPunchRange(punchIn: r.snapped.start, punchOut: r.snapped.end, commit: false, snapped: true, shown: r.shown)
    }

    /// The drag's end (or the system took it away): the landed range becomes the project's, one
    /// undo step; a scroll or a tap leaves the range as it was.
    private func ended() {
        guard let p = press else { return }
        press = nil
        if !p.scroll, p.moved, let s = session.loopDrag.punch {
            session.setPunchRange(punchIn: s.start, punchOut: s.end, commit: true, snapped: true)
        } else {
            session.restorePunch()
        }
        ToolCursor.setRulerResize(hoverEnd)
    }
}

/// Label Punch's band: the cycle's band (LocatorBandLayer) in red, shaded by the take's phase.
/// Equatable: the song position moving redraws it only when the phase changes; a drag step
/// reaches the band layer inside through the drag box it watches.
struct PunchBand: View, Equatable {
    let drag: LoopDragBox
    let map: BeatMap
    let width: CGFloat
    let height: CGFloat
    let transport: TransportState
    let lit: Bool
    let phase: PunchPhase

    static func == (a: PunchBand, b: PunchBand) -> Bool {
        a.drag === b.drag && a.map == b.map && a.width == b.width && a.height == b.height
            && a.transport == b.transport && a.lit == b.lit && a.phase == b.phase
    }

    var body: some View {
        LocatorBandLayer(drag: drag, which: .punch, map: map, width: width, height: height, transport: transport,
                         lit: lit, fill: Hardware.ledRed.opacity(PunchRulerView.bandOpacity(phase)))
    }
}

/// The run-up shading before punch in (and its caption where it has room). Watches the drag box
/// so it follows the cycle start and punch in while either is dragged.
struct PunchRunUpLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    let map: BeatMap
    let width: CGFloat
    let height: CGFloat
    let beatsPerBar: Double
    let transport: TransportState

    var body: some View {
        let live: TransportState = drag.applied(to: transport)
        let h: CGFloat = height
        let runUp = zone(live)
        ZStack(alignment: .topLeading) {
            if let r = runUp {
                let rx0 = map.x(r.from), rx1 = map.x(r.to)
                RulerBand(x0: rx0, x1: rx1, width: width, minWidth: 0, grip: 0, gripShade: 0, corner: 2,
                          height: h - 14, fill: Hardware.textSecondary.opacity(0.16))
                    .offset(y: 7)
                // Its caption only where it has room (left of the punch band).
                let room: CGFloat = map.x(drag.shownPunch(transport).start) - max(rx0, 0) - 8
                if room >= 52 {
                    Text(live.loopEnabled ? "RUN-UP (CYCLE)" : "RUN-UP")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(1).fixedSize()
                        .frame(width: room, height: h, alignment: .center)
                        .clipped()
                        .offset(x: max(rx0, 0) + 4)
                }
            }
        }
        .frame(width: width, height: h, alignment: .topLeading)
    }

    /// The run-up stretch to shade (From Playhead with Cycle off has no fixed run-up: nil).
    private func zone(_ live: TransportState) -> (from: Double, to: Double)? {
        if !live.loopEnabled && live.punchRunUpBars == 0 { return nil }
        return PunchRange.runUpZone(cycleOn: live.loopEnabled, cycleStart: live.loopStartBeats, playhead: .infinity,
                                    punchIn: live.punchInBeats, beatsPerBar: beatsPerBar, runUpBars: live.punchRunUpBars)
    }
}

/// The track headers' row beside the punch ruler: what the take is doing and the punch menu
/// (locators at the playhead or the cycle, Run-Up, Label Punch off).
struct PunchRulerHeader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock

    var body: some View {
        let t = session.project.transport
        HStack(spacing: 8) {
            TransportReader(clock.position) { tel in
                PunchPhaseLamp(phase: PunchPhase.of(recording: tel.recording, playing: tel.playing, position: tel.positionBeats,
                                                    punchIn: t.punchInBeats, punchOut: t.punchOutBeats))
                    .equatable()
            }
            PunchRangeReadout(drag: session.loopDrag, transport: t)
            Spacer(minLength: 4)
            Menu {
                LabelPunchItems(session: session)
            } label: {
                HStack(spacing: 3) {
                    Text(t.loopEnabled ? "RUN-UP CYCLE" : PunchRunUp.shortLabel(t.punchRunUpBars))
                        .font(.system(size: 9, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(Hardware.textSecondary)
                .frame(height: PunchRulerView.height - 6)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Label Punch options")
        }
        .padding(.horizontal, 12)
        .frame(height: PunchRulerView.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

/// The punch header's lamp and state word.
struct PunchPhaseLamp: View, Equatable {
    let phase: PunchPhase

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(phase == .punching ? Hardware.ledRed : Hardware.ledRed.opacity(phase == .runUp ? 0.5 : 0.18))
                .frame(width: 8, height: 8)
            Text(phase.label).font(.system(size: 9, weight: .bold).monospacedDigit())
                .foregroundStyle(phase == .punching ? Hardware.ledRed : Hardware.textSecondary)
                .lineLimit(1).fixedSize()
                .frame(width: 60, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The punch header's readout of the locators ("IN 5.1  OUT 9.1"), live while the band is
/// dragged (where it will land on the snap).
struct PunchRangeReadout: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    @EnvironmentObject var session: Session
    let transport: TransportState

    var body: some View {
        let live = drag.applied(to: transport)
        Text("IN \(session.punchPosition(live.punchInBeats))  OUT \(session.punchPosition(live.punchOutBeats))")
            .font(.system(size: 10, weight: .heavy).monospacedDigit())
            .foregroundStyle(drag.punch == nil ? Hardware.textPrimary : Hardware.ledRed)
            .lineLimit(1).minimumScaleFactor(0.6)
            .accessibilityLabel("Label Punch \(session.punchLabel)")
    }
}
