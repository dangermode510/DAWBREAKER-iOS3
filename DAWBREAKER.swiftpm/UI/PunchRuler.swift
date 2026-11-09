// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Label Punch's own ruler
//
// While Label Punch is on, a second ruler opens right under the bar ruler (its own row: the
// Tracks area's ruler column grows by `PunchRulerView.height`, the track headers get a matching
// row, nothing is drawn over the cycle or the bar numbers). It uses the same beat ↔ x map as the
// bar ruler, the grid and the regions (Model/Timeline.swift), so its bar lines sit on theirs.
//
//   Locators   a red line at punch in and at punch out, each with its own tab ("IN 5.1",
//              "OUT 9.1"). Drag a tab or a line to move that locator, the band between them to
//              move both, an empty stretch of the ruler to draw a new range. Snapped to the
//              arrangement's snap; one undo step per drag.
//   Run-up     the stretch played before punch in, shaded: with Cycle on, from the cycle start
//              (the wider loop gives the run-up on every lap); with Cycle off, the Run-Up
//              setting (1, 2, 4 or 8 bars; From Playhead shades nothing).
//   Live       while a take runs, the band shows where it is: dim in the run-up, bright while
//              recording, faded once released (playback carries on). Only that band reads the
//              song position (a small view), so the ruler itself never redraws per frame.

struct PunchRulerView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let map: BeatMap
    let beatsPerBar: Double
    let width: CGFloat
    let transport: TransportState
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    private enum Drag: Equatable { case none, punchIn, punchOut, body(offset: Double), drawing(from: Double), waiting, scroll }
    @State private var drag: Drag = .none
    /// The locators and the hand-scroll count when the press began: a press that turns out to be
    /// a scroll (Model/CycleRuler.swift › RulerPress) puts the locators back.
    @State private var before: (punchIn: Double, punchOut: Double, handMoves: Int)? = nil
    /// What pressed (finger or click / Pencil) and whether a scroll ran, over the whole press.
    @State private var pressKind: RulerPress.Kind? = nil
    @State private var scrollSeen = false
    /// The trackpad / mouse pointer is over a locator (its line or its tab): resize pointer.
    @State private var hoverLocator = false

    /// The punch ruler's row height.
    static let height: CGFloat = 30
    /// The locator tabs.
    /// The locator tabs (50 % bigger than the first 16 × 54 / 62 pt, so a finger catches them).
    static let tabHeight: CGFloat = 24
    static let inTabWidth: CGFloat = 81
    static let outTabWidth: CGFloat = 93
    /// How far from a locator line a touch still grabs it (same reach as the cycle's ends).
    static let grabSlop: CGFloat = CGFloat(CycleRange.grabSlop)
    /// The locator line (40 % thicker than the first 2 pt) and its flag (50 % bigger than 10 × 6).
    static let lineWidth: CGFloat = 2.8
    static let flagSize = CGSize(width: 15, height: 9)

    /// The transport with a running ruler drag's locators in place (Model/LiveBoxes.swift).
    private var live: TransportState { session.loopDrag.applied(to: transport) }

    // Watches the small drag box: a locator drag redraws this ruler, never the lanes.
    var body: some View { Watching(session.loopDrag) { Watching(session.gesture) { ruler } } }

    @ViewBuilder private var ruler: some View {
        let h = PunchRulerView.height
        let px0 = map.x(live.punchInBeats)
        let px1 = map.x(live.punchOutBeats)
        let tabs = PunchTabs.layout(inX: Double(px0), outX: Double(px1),
                                    inWidth: Double(PunchRulerView.inTabWidth), outWidth: Double(PunchRulerView.outTabWidth),
                                    gap: Double(PunchRulerView.flagSize.width / 2 + 2))   // clear of the flags
        // From Playhead (Cycle off) has no fixed run-up to shade.
        let runUp = !live.loopEnabled && live.punchRunUpBars == 0 ? nil : PunchRange.runUpZone(cycleOn: live.loopEnabled, cycleStart: live.loopStartBeats,
                                         playhead: .infinity, punchIn: live.punchInBeats,
                                         beatsPerBar: beatsPerBar, runUpBars: live.punchRunUpBars)
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Hardware.rail)
            Rectangle().fill(Hardware.ledRed.opacity(0.05))
            // Bar lines, on the same x as the grid's and the bar ruler's.
            Canvas { context, size in
                let barStep = beatsPerBar * Double(RulerBars.step(pointsPerBar: map.pointsPerBeat * beatsPerBar))
                for b in map.lines(step: barStep, width: size.width) {
                    context.fill(Path(CGRect(x: map.x(b) - 0.5, y: 0, width: 1, height: size.height)),
                                 with: .color(Hardware.textSecondary.opacity(0.22)))
                }
                // The divider from the bar ruler above.
                context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 1)), with: .color(Color.black.opacity(0.35)))
            }
            .frame(width: width, height: h)
            .allowsHitTesting(false)
            // Run-up.
            if let r = runUp {
                let rx0 = map.x(r.from), rx1 = map.x(r.to)
                RulerBand(x0: rx0, x1: rx1, width: width, minWidth: 0, grip: 0, gripShade: 0, corner: 2,
                          height: h - 14, fill: Hardware.textSecondary.opacity(0.16))
                    .offset(y: 7)
                    .allowsHitTesting(false)
                // Its caption only where it has room (left of punch in's tab when that sits outside).
                let room = (tabs.outside ? CGFloat(tabs.inTab) : px0) - max(rx0, 0) - 8
                if room >= 52 {
                    Text(live.loopEnabled ? "RUN-UP (CYCLE)" : "RUN-UP")
                        .font(.system(size: 9, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(1).fixedSize()
                        .frame(width: room, height: h, alignment: .center)
                        .clipped()
                        .offset(x: max(rx0, 0) + 4)
                        .allowsHitTesting(false)
                }
            }
            // The punch band, live while a take runs.
            TransportReader(clock.position) { t in
                PunchLiveBand(phase: PunchPhase.of(recording: t.recording, playing: t.playing, position: t.positionBeats,
                                                   punchIn: live.punchInBeats, punchOut: live.punchOutBeats),
                              x0: px0, x1: px1, width: width, height: h - 6)
                    .equatable()
            }
            .offset(y: 3)
            .allowsHitTesting(false)
            // The locators: a line and a tab each.
            PunchLocatorLine(x: px0, height: h, width: width)
            PunchLocatorLine(x: px1, height: h, width: width)
            PunchLocatorTab(title: "IN \(session.punchPosition(live.punchInBeats))", width: PunchRulerView.inTabWidth,
                            lit: drag == .punchIn)
                .offset(x: CGFloat(tabs.inTab), y: (h - PunchRulerView.tabHeight) / 2)
            PunchLocatorTab(title: "OUT \(session.punchPosition(live.punchOutBeats))", width: PunchRulerView.outTabWidth,
                            lit: drag == .punchOut)
                .offset(x: CGFloat(tabs.outTab), y: (h - PunchRulerView.tabHeight) / 2)
        }
        .frame(width: width, height: h, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if before == nil { before = (live.punchInBeats, live.punchOutBeats, session.arrangeScroll.handMoves) }
                guard drag != .scroll, let b = before else { return }
                if let k = PressDown.rulerKind, pressKind != .pointer { pressKind = k }
                if session.touchScrollActive { scrollSeen = true }
                if RulerPress.isScroll(pressed: pressKind, multiTouched: PressDown.multiTouched, scrollSeen: scrollSeen,
                                       viewMoved: b.handMoves != session.arrangeScroll.handMoves) {
                    // A trackpad scroll (or two fingers) reaching the ruler: the locators stay put.
                    if drag != .none && drag != .waiting { session.setPunchRange(punchIn: b.punchIn, punchOut: b.punchOut, commit: false) }
                    drag = .scroll
                    return
                }
                step(g, px0: px0, px1: px1, tabs: tabs)
            }
            .onEnded { _ in
                switch drag {
                case .none, .waiting: break
                case .scroll:
                    if let b = before { session.setPunchRange(punchIn: b.punchIn, punchOut: b.punchOut, commit: true) }
                default: session.setPunchRange(punchIn: live.punchInBeats, punchOut: live.punchOutBeats, commit: true)
                }
                drag = .none
                before = nil
                pressKind = nil
                scrollSeen = false
                ToolCursor.setRulerResize(hoverLocator)
            })
        // Trackpad / mouse: over a locator's line or tab the pointer turns into the resize pointer.
        .onContinuousHover { phase in
            var over = false
            if case .active(let p) = phase {
                over = PunchRulerView.onLocator(x: p.x, px0: px0, px1: px1, tabs: tabs)
            }
            if over != hoverLocator { hoverLocator = over }
            if before == nil { ToolCursor.setRulerResize(over) }
        }
        .onDisappear { ToolCursor.setRulerResize(false) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Punch ruler")
        .accessibilityValue(session.punchLabel)
    }

    /// True when `x` is on punch in's or punch out's tab or within reach of either line.
    static func onLocator(x: CGFloat, px0: CGFloat, px1: CGFloat, tabs: (inTab: Double, outTab: Double, outside: Bool)) -> Bool {
        let onIn = x >= CGFloat(tabs.inTab) && x <= CGFloat(tabs.inTab) + inTabWidth
        let onOut = x >= CGFloat(tabs.outTab) && x <= CGFloat(tabs.outTab) + outTabWidth
        return onIn || onOut || min(abs(x - px0), abs(x - px1)) < grabSlop
    }

    /// One step of a drag on the punch ruler.
    private func step(_ g: DragGesture.Value, px0: CGFloat, px1: CGFloat, tabs: (inTab: Double, outTab: Double, outside: Bool)) {
        let beat = map.beat(at: g.location.x)
        let minLen = max(PunchRange.minimumBeats, session.arrangementSnapBeats)
        let t = live
        switch drag {
        case .scroll: return
        case .none:
            let sx = g.startLocation.x
            let onInTab = sx >= CGFloat(tabs.inTab) && sx <= CGFloat(tabs.inTab) + PunchRulerView.inTabWidth
            let onOutTab = sx >= CGFloat(tabs.outTab) && sx <= CGFloat(tabs.outTab) + PunchRulerView.outTabWidth
            let dl = abs(sx - px0), dr = abs(sx - px1)
            if onInTab { drag = .punchIn }
            else if onOutTab { drag = .punchOut }
            else if min(dl, dr) < PunchRulerView.grabSlop { drag = dl <= dr ? .punchIn : .punchOut }
            else if sx > px0 && sx < px1 { drag = .body(offset: map.beat(at: sx) - t.punchInBeats) }
            else { drag = .waiting }       // a tap here changes nothing; a drag draws a new range
            if case .waiting = drag {} else { step(g, px0: px0, px1: px1, tabs: tabs) }
        case .waiting:
            if abs(g.translation.width) >= 4 {
                drag = .drawing(from: max(0, map.beat(at: g.startLocation.x)))
                step(g, px0: px0, px1: px1, tabs: tabs)
            }
        case .drawing(let from):
            let r = PunchRange.normalized(from, beat)
            session.setPunchRange(punchIn: r.punchIn, punchOut: max(r.punchOut, r.punchIn + minLen), commit: false)
        case .punchIn:
            ToolCursor.setRulerResize(true)
            session.setPunchRange(punchIn: min(beat, t.punchOutBeats - minLen), punchOut: t.punchOutBeats, commit: false)
        case .punchOut:
            ToolCursor.setRulerResize(true)
            session.setPunchRange(punchIn: t.punchInBeats, punchOut: max(beat, t.punchInBeats + minLen), commit: false)
        case .body(let off):
            let len = t.punchOutBeats - t.punchInBeats
            let ns = max(0, beat - off)
            session.setPunchRange(punchIn: ns, punchOut: ns + len, commit: false)
        }
    }
}

/// The punch band between the locators. Equatable: it redraws only when the take's phase (or
/// the band itself) changes, not on every frame the song position moves.
struct PunchLiveBand: View, Equatable {
    let phase: PunchPhase
    let x0: CGFloat
    let x1: CGFloat
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let opacity: Double
        switch phase {
        case .idle: opacity = 0.42
        case .runUp: opacity = 0.55
        case .punching: opacity = 0.95
        case .released: opacity = 0.25
        }
        return RulerBand(x0: x0, x1: x1, width: width, minWidth: 2, grip: 0, gripShade: 0, corner: 2,
                         height: height, fill: Hardware.ledRed.opacity(opacity))
    }
}

/// A punch locator's line: full height of the punch ruler, with a small flag at the top.
struct PunchLocatorLine: View {
    let x: CGFloat
    let height: CGFloat
    let width: CGFloat

    var body: some View {
        if x >= -8 && x <= width + 8 {
            ZStack(alignment: .top) {
                Rectangle().fill(Hardware.ledRed).frame(width: PunchRulerView.lineWidth, height: height)
                PunchFlag().fill(Hardware.ledRed).frame(width: PunchRulerView.flagSize.width, height: PunchRulerView.flagSize.height)
            }
            .frame(width: PunchRulerView.flagSize.width, height: height)
            .offset(x: x - PunchRulerView.flagSize.width / 2)
            .allowsHitTesting(false)
        }
    }
}

/// The flag at the top of a locator line: a small triangle pointing down at the line.
struct PunchFlag: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// A locator's tab ("IN 5.1" / "OUT 9.1"): the handle to grab.
struct PunchLocatorTab: View {
    let title: String
    let width: CGFloat
    let lit: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .heavy).monospacedDigit())
            .foregroundStyle(Color.white)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: width, height: PunchRulerView.tabHeight)
            .background(ZStack {
                RoundedRectangle(cornerRadius: 4).fill(Hardware.ledRed.opacity(lit ? 1 : 0.88))
                RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(lit ? 0.9 : 0.35), lineWidth: 1)
            })
            .allowsHitTesting(false)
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
            Text("LABEL PUNCH").font(.system(size: 10, weight: .heavy)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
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
