// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The Song End marker in the Tracks area (rules in Model/SongEnd.swift)
//
// SongEndShade  past the end: shaded over the rulers and the lanes, the end's line down
//               through them. Takes no touches.
// SongEndFlag   the flag in the bar-number row, drawn over the playhead so it can always be
//               grabbed: drag it sideways to make the song shorter or longer (it lands on a bar
//               line), past the edge of the lanes they scroll that way and the flag stays under
//               the finger. One undo step when it is let go.
//
// Both watch only the small drag box (Session.loopDrag), so a drag step redraws them and nothing
// else: the lanes, headers and clips are never rebuilt while the marker moves.

struct SongEndShade: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    let map: BeatMap
    /// The project's song length (bars) and metre.
    let bars: Int
    let beatsPerBar: Int
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let x = map.x(SongEnd.beats(bars: drag.shownSongEnd(bars), beatsPerBar: beatsPerBar))
        let shade = Hardware.graphiteDeep, line = Hardware.accent
        Canvas { context, size in
            guard x <= size.width + 1 else { return }
            let from = min(size.width, max(0, x))
            context.fill(Path(CGRect(x: from, y: 0, width: size.width - from, height: size.height)), with: .color(shade))
            if x >= -1 {
                context.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(line.opacity(0.9)))
            }
        }
        .frame(width: width, height: height)
        .allowsHitTesting(false)
    }
}

struct SongEndFlag: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var drag: LoopDragBox
    let map: BeatMap
    let bars: Int
    let beatsPerBar: Int
    /// The bar-number row of the bar ruler: its top and height (the flag sits in it).
    let rowTop: CGFloat
    let rowHeight: CGFloat
    let width: CGFloat
    @EnvironmentObject var session: Session
    /// A two-finger trackpad / mouse scroll passing over never moves the marker (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    /// The drag in hand (a box, so the edge scroll's frame loop reads the finger as it is now).
    @State private var hold = Hold()
    @State private var hover = false

    final class Hold {
        /// Song beats from the beat under the finger to the end when the flag was grabbed (it
        /// never jumps onto the finger); nil = no drag.
        var grab: Double? = nil
        /// The finger, x from the lanes' left edge.
        var fingerX: CGFloat = 0
    }

    var body: some View {
        let shownBars = drag.shownSongEnd(bars)
        let x = map.x(SongEnd.beats(bars: shownBars, beatsPerBar: beatsPerBar))
        let flagW = CGFloat(SongEnd.flagWidth), slop = CGFloat(SongEnd.grabSlop)
        let lit = drag.songEnd != nil || hover
        let onScreen = x >= -slop && x <= width + flagW + slop
        ZStack(alignment: .topTrailing) {
            SongEndPennant()
                .fill(Hardware.accent.opacity(lit ? 1 : 0.85))
                .frame(width: flagW, height: max(8, rowHeight - 4))
                .scaleEffect(lit ? 1.12 : 1, anchor: .trailing)
                .animation(.easeOut(duration: 0.12), value: lit)
                .padding(.top, 2)
                .padding(.trailing, slop)
        }
        // The press area is SongEnd.grabs: the flag, half the slop before it, the slop after the line.
        .frame(width: flagW + slop * 1.5, height: rowHeight, alignment: .topTrailing)
        .contentShape(Rectangle())
        .offset(x: x - flagW - slop / 2, y: rowTop)
        .opacity(onScreen ? 1 : 0)
        .allowsHitTesting(onScreen)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(PlayheadView.space))
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                // A second finger: a scroll or zoom, the marker goes back.
                if PressDown.count >= 2 || PressDown.multiTouched { takeBack(); return }
                if hold.grab == nil {
                    let end = SongEnd.beats(bars: session.project.lengthBars, beatsPerBar: beatsPerBar)
                    hold.grab = end - session.arrangeScroll.map.beat(at: g.startLocation.x)
                    ToolCursor.setResizePointer(true)
                }
                hold.fingerX = g.location.x
                step()
                // Past the edge of the lanes: they scroll that way and the flag stays under the finger.
                let box = session.arrangeScroll
                EdgeScroller.shared.follow(finger: CGPoint(x: g.location.x, y: rowTop + rowHeight / 2),
                                           heading: CGSize(width: g.translation.width, height: 0),
                                           view: CGRect(x: 0, y: 0, width: box.lanesViewWidth, height: Double(rowTop + rowHeight))) { dx, _ in
                    guard hold.grab != nil else { EdgeScroller.shared.stop(); return }
                    if dx != 0 {
                         // Only the end-marker drag may move the viewport into newly
                         // created bars. Ordinary scrolling stays inside the song.
                         session.arrangeFollowPause.scrolled()
                         let limit = SongEnd.beats(bars: SongEnd.maximumBars, beatsPerBar: beatsPerBar)
                         let start = min(max(0, box.beats + dx / box.pointsPerBeat),
                                         max(0, limit - box.lanesViewWidth / box.pointsPerBeat))
                         if start != box.beats { box.beats = start }
                     }
                    step()
                }
            }
            .onEnded { g in
                EdgeScroller.shared.stop()
                guard pressGate.end(g.startLocation), hold.grab != nil else { takeBack(); return }
                hold.grab = nil
                ToolCursor.setResizePointer(hover)
                session.commitSongEnd()
                session.clampArrangeScroll()
            })
        .onContinuousHover { phase in
            if case .active = phase { hover = true } else { hover = false }
            if hold.grab == nil { ToolCursor.setResizePointer(hover) }
        }
        .onDisappear { if hold.grab != nil { takeBack() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Song end")
        .accessibilityValue("Bar \(shownBars + 1)")
        .accessibilityAdjustableAction { direction in
            let step: Int
            switch direction {
            case .increment: step = 1
            case .decrement: step = -1
            @unknown default: step = 0
            }
            let next = SongEnd.clamped(session.project.lengthBars + step)
            session.dragSongEnd(toBeat: SongEnd.beats(bars: next, beatsPerBar: beatsPerBar))
            session.commitSongEnd()
            session.clampArrangeScroll()
        }
    }

    /// One drag step: the marker lands on the bar line nearest the finger (lanes' scroll included).
    private func step() {
        guard let grab = hold.grab else { return }
        session.dragSongEnd(toBeat: session.arrangeScroll.map.beat(at: hold.fingerX) + grab)
    }

    /// The drag was cancelled or taken over by a scroll: the marker goes back.
    private func takeBack() {
        EdgeScroller.shared.stop()
        hold.grab = nil
        ToolCursor.setResizePointer(false)
        session.cancelSongEnd()
        session.clampArrangeScroll()
    }
}

/// The Song End flag: a pennant hanging left of the end line, its point to the left.
struct SongEndPennant: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.3, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.3, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
