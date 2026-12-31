// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Step Sequencer pop-up window (rebuilt 2026-11-09)
//
// E (or the Editors key) with a step sequencer's main selected, + › Step Sequencer, or a kit or
// pattern from the Library opens the grid (Editors/BeatSequencerView.swift) in this window over the
// workspace, the same kind of window as the floating FX rack (UI/FloatingRackWindow.swift): drag the
// title bar to move it; drag its left, right or bottom edge, or the grip in its lower-right corner,
// to resize it. It stays inside the workspace and never gets smaller than `minimumSize`.
//
//   resizing   like a drum-machine pad window: it opens 2 bars wide (32 steps, `twoBarWidth`) every
//              time. Stretch it and the 2 bars' keys grow; stretch it past `fourBarWidth` and it
//              shows all 4 bars (64 steps), the keys filling the width. Never narrower than 2 bars
//              at the smallest key (`minimumSize`). While 2 bars show, two fingers sideways (or a
//              trackpad / mouse scroll) move to bars 3–4.
//   COPY       (title bar) bars 1–2 also play in bars 3–4 and the pattern becomes 64 steps.
//   ⤢          fills the workspace; again puts it back.
//
// Where each sequencer's window was left is remembered (Session.sequencerWindowFrame); it shows
// while its main or one of its lanes is focused (Model/Session+TrackWindows.swift). E again or ✕
// closes it. The
// resize handles sit in the window's own margin, never over a key or a lane's buttons. While a move
// or resize is in progress only this view redraws; the session gets the frame when the finger lifts.

enum BeatWindowGeometry {
    static let titleHeight: CGFloat = 40
    static let edge: CGFloat = 14
    /// The bottom margin: the bottom edge handle and the corner grip live in it.
    static let bottomMargin: CGFloat = 24
    /// Everything across the window that isn't keys when its inspector is closed by default.
    static let chromeWidth: CGFloat = BeatSequencerView.narrowChromeWidth + 2 * edge
    /// A docked inspector reserves this additional chrome; on narrower windows it overlays.
    static let inspectorChromeWidth: CGFloat = BeatSequencerView.chromeWidth + 2 * edge
    /// Open on 2 bars with the inspector closed. On reaching fourBarWidth, all 64 keys fit.
    static let twoBarWidth: CGFloat = chromeWidth + BeatViewport.twoBarOpening
    static let fourBarWidth: CGFloat = chromeWidth + BeatViewport.fourBarMinimum
    static let minimumSize = CGSize(width: chromeWidth + BeatViewport.twoBarMinimum, height: 480)

    /// Mirrors BeatSequencerView's measured grid width. An explicitly opened inspector overlays
    /// instead of consuming keys when a complete two-bar grid cannot fit alongside it.
    static func keyViewport(windowWidth: CGFloat, inspectorShown: Bool, scroll: CGFloat = 0) -> BeatViewport {
        let faceWidth = max(0, windowWidth - 2 * edge)
        let docked = inspectorShown && BeatSequencerView.inspectorFits(width: faceWidth)
        let chrome = docked ? inspectorChromeWidth : chromeWidth
        return BeatViewport(available: max(60, windowWidth - chrome), scroll: scroll)
    }

    /// Where the window opens the first time: 2 bars wide (as much as fits), centred, near the bottom.
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = max(minimumSize.width, min(twoBarWidth, bounds.width))
        let h = min(max(minimumSize.height, bounds.height * 0.75), 700)
        return clamp(CGRect(x: (bounds.width - w) / 2, y: bounds.height - h - 16, width: w, height: h), in: bounds)
    }

    /// Inside the workspace, at least the minimum.
    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }

    static func dragged(_ r: CGRect, handle: WindowFrames.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}

/// Draws the window while one is open. Fills the workspace but takes no touches outside the
/// window itself (the layer has no background of its own).
struct BeatSequencerLayer: View {
    @EnvironmentObject var session: Session

    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        GeometryReader { geo in
            if let id = session.floatingSequencerID, !session.popUpsHidden {
                // Rises into place; slides off to the screen edge on close or hide (UI/Motion.swift). Each sequencer's window is its
                // own: focusing another sequencer swaps one for the other.
                BeatSequencerWindow(mainID: id, bounds: geo.size)
                    .id(id)
                    .transition(.popUpWindow(edge: .leading))
            }
        }
        .motion(.window, value: session.floatingSequencerID)
        .motion(.window, open: !session.popUpsHidden)
    }
}

private struct BeatSequencerWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let mainID: UUID
    let bounds: CGSize
    @EnvironmentObject var session: Session
    /// Where the window was before ⤢ filled the workspace (nil = not filling it).
    @State private var beforeFill: CGRect? = nil
    /// This window's gesture shield: the grid inside it may two-finger scroll; the lanes behind may not.
    @State private var shieldID = UUID()

    private typealias G = BeatWindowGeometry

    private var saved: CGRect {
        G.clamp(session.sequencerWindowFrame(mainID) ?? G.defaultFrame(in: bounds), in: bounds)
    }

    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        FloatingWindowFrame(frame: saved,
                            handles: WindowHandles(titleHeight: G.titleHeight, edge: G.edge, bottom: G.bottomMargin,
                                                   grip: .key, name: "step sequencer"),
                            dragged: { G.dragged($0, handle: $1, by: $2, in: bounds) },
                            ended: { session.setSequencerWindowFrame(mainID, $0); beforeFill = nil }) { f, mover in
            window(f, mover)
        }
        .onChange(of: bounds) { _ in
            if let r = session.sequencerWindowFrame(mainID) {
                let c = G.clamp(r, in: bounds)
                if c != r { session.setSequencerWindowFrame(mainID, c) }
            }
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = 12
        return VStack(spacing: 0) {
            titleBar(mover)
            BeatSequencerView(mainID: mainID, shieldID: shieldID)
                .id(mainID)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped().dawMenuClip().contentShape(Rectangle())
                // The resize handles' margin: they never sit over a key or a lane's buttons.
                .padding(.horizontal, G.edge)
                .padding(.bottom, G.bottomMargin)
        }
        .frame(width: f.width, height: f.height)
        .windowBody(corner: corner)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(paletteWatch.highlight, lineWidth: 1).allowsHitTesting(false))
        // Two-finger scroll, pinch and trackpad / mouse scrolls in here stay in here.
        .shieldsGestures(id: shieldID)
        .floatingWindow(.window(.sequencer))
        // The window's shade is a shape behind it (one pass), never a .shadow on the live face.
        .windowShade(corner: corner, opacity: 0.5, radius: 18, y: 8)
    }

    private var title: String {
        "STEP SEQUENCER · \(session.project.track(mainID)?.name ?? "SEQ")"
    }

    private func titleBar(_ mover: WindowMover) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
            HelpButton(window: "Step Sequencer")
            Spacer(minLength: 8)
            titleKey(icon: "doc.on.doc", text: "COPY 1–2 → 3–4", name: "Copy bars 1 and 2 onto bars 3 and 4") {
                session.copySequencerBarsForward(mainID: mainID)
            }
            titleKey(icon: beforeFill == nil ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left", text: nil,
                     name: beforeFill == nil ? "Fill the workspace" : "Back to its size") {
                if let back = beforeFill {
                    session.setSequencerWindowFrame(mainID, G.clamp(back, in: bounds))
                    beforeFill = nil
                } else {
                    beforeFill = saved
                    session.setSequencerWindowFrame(mainID, CGRect(origin: .zero, size: bounds))
                }
            }
            titleKey(icon: "xmark", text: nil, name: "Close the step sequencer") { session.closeSequencerWindow() }
        }
        .padding(.horizontal, 12)
        .frame(height: G.titleHeight)
        .background(Hardware.windowPlate)
        .contentShape(Rectangle())
        .gesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) window. Drag to move")
    }

    private func titleKey(icon: String, text: String?, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                if let text { Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1) }
            }
            .foregroundStyle(paletteWatch.textPrimary)
            .padding(.horizontal, 10).frame(minWidth: 40).frame(height: 28)
            .stepChip(paletteWatch, corner: 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}
