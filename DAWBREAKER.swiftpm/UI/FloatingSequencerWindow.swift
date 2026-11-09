// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Step Sequencer window (2026-11-07)
//
// E (or the Editors key) with a sequencer stack, one of its lanes or one of their clips selected
// opens the stack's step sequencer (Editors/StepSequencerView.swift) in this window over the
// workspace, the same kind of window as the floating FX rack (UI/FloatingRackWindow.swift): drag
// the title bar to move it; drag its left, right or bottom edge, or the grip in its lower-right
// corner, to resize it. It stays inside the workspace and never gets smaller than `minimumSize`.
// Where it was left is remembered (Session.sequencerWindowFrame). E again or ✕ closes it.
//
//   keys      always one size (SequencerViewport.keyWidth): resizing never shrinks or stretches them.
//             The window first opens 2 bars wide (`twoBarWidth`); wider shows more bars, all 4 from
//             `fourBarWidth`. Two fingers sideways (or a trackpad / mouse scroll) move the grid
//             through the bars. Bars past the pattern's length are empty (dimmed); lighting a step
//             there makes the pattern longer.
//   COPY 1–2 → 3–4   (title bar) copies what plays in bars 1–2 of every lane onto bars 3–4 and
//             makes the pattern 4 bars (Session.copySequencerBarsForward).
//
// The resize handles sit in the window's own margin, never over a key or a lane's buttons.
// While a move or resize is in progress only this view redraws; the session gets the new frame
// once, when the finger lifts.

enum SequencerWindowGeometry {
    static let minimumSize = CGSize(width: 640, height: 320)
    static let titleHeight: CGFloat = 40
    static let edge: CGFloat = 14
    /// The bottom margin: the bottom edge handle and the corner grip live in it.
    static let bottomMargin: CGFloat = 24
    /// Everything across the window that isn't keys: lane headers, the dice / ✕ column and the
    /// resize margins.
    static let chromeWidth: CGFloat = SequencerStackView.headerWidth + SequencerStackView.sideWidth + 2 * edge
    /// Wide enough for bars 1–2 at the key size (the window's first size) / for all 4 bars.
    static let twoBarWidth: CGFloat = chromeWidth + 32 * SequencerViewport.keyWidth
    static let fourBarWidth: CGFloat = chromeWidth + SequencerViewport.contentWidth

    /// Where the window opens the first time: 2 bars wide (as much as fits), centred, near the bottom.
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = max(minimumSize.width, min(twoBarWidth, bounds.width))
        let h = min(max(minimumSize.height, bounds.height * 0.7), 640)
        return clamp(CGRect(x: (bounds.width - w) / 2, y: bounds.height - h - 16, width: w, height: h), in: bounds)
    }

    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        FloatingRackGeometry.clamp(r, in: bounds, minimum: minimumSize)
    }

    static func dragged(_ r: CGRect, handle: FloatingRackGeometry.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        FloatingRackGeometry.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}

/// Draws the window while one is open. Fills the workspace but takes no touches outside the
/// window itself (the layer has no background of its own).
struct FloatingSequencerLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        GeometryReader { geo in
            if let id = session.floatingSequencerID {
                // Rises into place and sinks away (UI/Motion.swift).
                FloatingSequencerWindow(mainID: id, bounds: geo.size)
                    .transition(.floatingWindow)
            }
        }
        .animation(Motion.window, value: session.floatingSequencerID)
    }
}

private struct FloatingSequencerWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let mainID: UUID
    let bounds: CGSize
    @EnvironmentObject var session: Session
    /// The frame while a move or resize is in progress (nil = the session's).
    @State private var live: CGRect? = nil
    @State private var startFrame: CGRect? = nil
    /// Where the window was before ⤢ filled the workspace (nil = not filling it).
    @State private var beforeFill: CGRect? = nil
    /// This window's gesture shield: the grid inside it may two-finger scroll; the lanes behind may not.
    @State private var shieldID = UUID()

    private typealias G = SequencerWindowGeometry

    private var saved: CGRect {
        G.clamp(session.sequencerWindowFrame ?? G.defaultFrame(in: bounds), in: bounds)
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let f = live ?? saved
        let corner: CGFloat = ShellTheme.isAlternate ? 12 : 8
        VStack(spacing: 0) {
            titleBar
            SequencerStackView(mainID: mainID, shieldID: shieldID)
                .id(mainID)          // fresh lane drop-downs and page per stack
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped().dawMenuClip().contentShape(Rectangle())
                // The resize handles' margin: they never sit over a key or a lane's buttons.
                .padding(.horizontal, G.edge)
                .padding(.bottom, G.bottomMargin)
        }
        .frame(width: f.width, height: f.height)
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(paletteWatch.popover))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(paletteWatch.highlight, lineWidth: 1).allowsHitTesting(false))
        .overlay(alignment: .leading) { edgeHandle(.left).frame(width: G.edge).padding(.top, G.titleHeight) }
        .overlay(alignment: .trailing) { edgeHandle(.right).frame(width: G.edge).padding(.top, G.titleHeight) }
        .overlay(alignment: .bottom) { edgeHandle(.bottom).frame(height: G.bottomMargin).padding(.horizontal, 30) }
        .overlay(alignment: .bottomTrailing) { cornerGrip }
        // Two-finger scroll, pinch and trackpad / mouse scrolls in here stay in here.
        .shieldsGestures(id: shieldID)
        // The window's shade is drawn by a shape behind it (one pass). A .shadow on the window
        // itself drew the whole live face (meters, screens, step lights) off screen again on every
        // change while music played.
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(paletteWatch.popover.shadow(.drop(color: .black.opacity(0.5), radius: 18, x: 0, y: 8)))
            .allowsHitTesting(false))
        .position(x: f.midX, y: f.midY)
        .onChange(of: bounds) { _ in
            if let r = session.sequencerWindowFrame {
                let c = G.clamp(r, in: bounds)
                if c != r { session.sequencerWindowFrame = c }
            }
        }
    }

    private var title: String {
        "STEP SEQUENCER · \(session.project.track(mainID)?.name ?? "SEQ")"
    }

    private var titleBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
            Spacer(minLength: 8)
            // COPY 1–2 → 3–4: bars 1–2 of every lane onto bars 3–4 (the pattern becomes 4 bars).
            Button { session.copySequencerBarsForward(mainID: mainID) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.doc").font(.system(size: 12, weight: .semibold))
                    Text("COPY 1–2 → 3–4").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
                .foregroundStyle(paletteWatch.textPrimary)
                .padding(.horizontal, 10).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(paletteWatch.control))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy bars 1 and 2 onto bars 3 and 4")
            // ⤢: the window fills the workspace; again puts it back.
            Button {
                if let back = beforeFill {
                    session.sequencerWindowFrame = G.clamp(back, in: bounds)
                    beforeFill = nil
                } else {
                    beforeFill = saved
                    session.sequencerWindowFrame = CGRect(origin: .zero, size: bounds)
                }
            } label: {
                Image(systemName: beforeFill == nil ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 40, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(paletteWatch.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(beforeFill == nil ? "Fill the workspace" : "Back to its size")
            Button { session.closeSequencerWindow() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 44, height: 28)
                    .background(RoundedRectangle(cornerRadius: 6).fill(paletteWatch.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close the step sequencer")
        }
        .padding(.horizontal, 12)
        .frame(height: G.titleHeight)
        .background(paletteWatch.panel)
        .overlay(alignment: .bottom) { Rectangle().fill(paletteWatch.divider).frame(height: 1) }
        .contentShape(Rectangle())
        .gesture(drag(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) window. Drag to move")
    }

    private func edgeHandle(_ h: FloatingRackGeometry.Handle) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(drag(h))
            .accessibilityHidden(true)
    }

    private var cornerGrip: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9, weight: .bold))
                .foregroundStyle(paletteWatch.textSecondary)
                .frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: 4).fill(paletteWatch.control.opacity(0.9)))
                .padding(3)
        }
        // Only as tall as the bottom margin: it never covers a lane.
        .frame(width: 30, height: G.bottomMargin)
        .contentShape(Rectangle())
        .gesture(drag(.corner))
        .accessibilityLabel("Resize the step sequencer window")
    }

    private func drag(_ h: FloatingRackGeometry.Handle) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { g in
                let start = startFrame ?? saved
                if startFrame == nil { startFrame = start }
                live = G.dragged(start, handle: h, by: g.translation, in: bounds)
            }
            .onEnded { _ in
                if let l = live { session.sequencerWindowFrame = l; beforeFill = nil }
                live = nil
                startFrame = nil
            }
    }
}
