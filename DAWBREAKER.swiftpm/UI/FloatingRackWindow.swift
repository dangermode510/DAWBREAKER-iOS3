// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The floating FX rack (2026-11-04: a resizable window that can be moved around)
//
// RACK / FX on any strip or header opens the track's Efx Rack (Audio FX only) in this window
// over the workspace. Drag the title bar to move it; drag its left, right or bottom edge, or the
// grip in its lower-right corner, to resize it. It always stays inside the workspace (between
// the top bar and the bottom bar) and never gets smaller than `minimumSize`. Where it was left
// is remembered for each track (Session.rackWindowFrame). Dock puts the rack back in the Plug-ins
// window (Session.setRackFloating); the docked rack's bar has Float to lift it out again. ✕ closes
// it (nothing is unloaded). Every track has its own rack window: only the focused track's shows
// (Model/Session+TrackWindows.swift).
//
// While a move or resize is in progress only this view redraws (local state); the session gets
// the new frame once, when the finger lifts.

enum FloatingRackGeometry {
    static let minimumSize = CGSize(width: 460, height: 300)
    static let titleHeight: CGFloat = 40
    static let edge: CGFloat = 14

    /// Where the window opens the first time: centred across, sitting near the bottom, tall
    /// enough for a whole face at the rack's face height (2026-11-06: much bigger faces).
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = min(max(minimumSize.width, bounds.width - 80), 1100)
        let h = min(max(minimumSize.height, bounds.height * 0.9), 800)
        return clamp(CGRect(x: (bounds.width - w) / 2, y: bounds.height - h - 16, width: w, height: h), in: bounds)
    }

    /// The frame kept inside `bounds` and at least the minimum size (as much of it as fits).
    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }

    /// A drag of `d` on `handle`, from the frame `r`, kept inside `bounds`.
    static func dragged(_ r: CGRect, handle: WindowFrames.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}

/// Draws the window when a rack is floating. Fills the workspace but takes no touches outside
/// the window itself (the layer has no background of its own).
struct FloatingRackLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { geo in
            if let id = session.floatingRackID, !session.popUpsHidden {
                // Rises into place and sinks away (UI/Motion.swift). Each track's rack is its own
                // window: focusing another track swaps one for the other.
                FloatingRackWindow(channelID: id, bounds: geo.size)
                    .id(id)
                    .transition(.floatingWindow)
            }
        }
        .motion(.window, value: session.floatingRackID)
        .motion(.window, value: session.popUpsHidden)
        .motion(.window, value: session.editorTilesWindows)
    }
}

private struct FloatingRackWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let bounds: CGSize
    @EnvironmentObject var session: Session
    /// Where the window was before ⤢ filled the workspace (nil = not filling it).
    @State private var beforeFill: CGRect? = nil

    private var saved: CGRect {
        FloatingRackGeometry.clamp(session.rackWindowFrame(channelID) ?? FloatingRackGeometry.defaultFrame(in: bounds), in: bounds)
    }

    var body: some View {
        FloatingWindowFrame(frame: saved, tile: session.editorTile(.rack(channelID)),
                            handles: WindowHandles(titleHeight: FloatingRackGeometry.titleHeight, edge: FloatingRackGeometry.edge,
                                                   bottom: FloatingRackGeometry.edge, grip: .soft, name: "rack"),
                            dragged: { FloatingRackGeometry.dragged($0, handle: $1, by: $2, in: bounds) },
                            ended: { session.setRackWindowFrame(channelID, $0); beforeFill = nil }) { f, mover in
            window(f, mover)
        }
        .onChange(of: bounds) { _ in
            // Rotation or a panel opening: keep the window on screen.
            if let r = session.rackWindowFrame(channelID) {
                let c = FloatingRackGeometry.clamp(r, in: bounds)
                if c != r { session.setRackWindowFrame(channelID, c) }
            }
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = ShellTheme.isAlternate ? 12 : 8
        return VStack(spacing: 0) {
            titleBar(mover)
            RackDrawerView(channelID: channelID)
                .id(channelID)        // fresh drawer state per track; each track's chain is its own
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped().dawMenuClip().contentShape(Rectangle())
        }
        .frame(width: f.width, height: f.height)
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(paletteWatch.popover))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        // Soft rim (light top left, shade bottom right) like every soft surface in the shell.
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(Neu.rim(paletteWatch), lineWidth: 1).allowsHitTesting(false))
        // Two-finger scroll, pinch and trackpad / mouse scrolls in here stay in here: the
        // arrangement behind never moves with them (UI/GestureShield.swift).
        .shieldsGestures()
        // The window's shade is drawn by a shape behind it (one pass). A .shadow on the window
        // itself drew the whole live face (meters, screens, step lights) off screen again on every
        // change while music played.
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(paletteWatch.popover.shadow(.drop(color: .black.opacity(0.5), radius: 18, x: 0, y: 8)))
            .allowsHitTesting(false))
    }

    private var title: String {
        guard let t = session.project.track(channelID) else { return "FX Rack" }
        return "EFX RACK \(t.rack.loadedCount)/\(Rack.slotCount) · \(t.name)"
    }

    private func titleBar(_ mover: WindowMover) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
            Spacer(minLength: 8)
            // ⤢: the window fills the workspace; again puts it back (the docked rack's ≡).
            Button {
                if let back = beforeFill {
                    session.setRackWindowFrame(channelID, FloatingRackGeometry.clamp(back, in: bounds))
                    beforeFill = nil
                } else {
                    beforeFill = saved
                    session.setRackWindowFrame(channelID, CGRect(origin: .zero, size: bounds))
                }
            } label: {
                Image(systemName: beforeFill == nil ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 40, height: 28)
                    .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(beforeFill == nil ? "Fill the workspace" : "Back to its size")
            Button { session.setRackFloating(false) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.bottomhalf.inset.filled").font(.system(size: 12, weight: .semibold))
                    Text("Dock").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(paletteWatch.textPrimary)
                .padding(.horizontal, 10).frame(height: 28)
                .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dock the rack in the Plug-ins window")
            Button { session.closeRack() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(paletteWatch.textPrimary)
                    .frame(width: 44, height: 28)
                    .neuRaised(paletteWatch.control, corner: 6, depth: 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close the rack")
        }
        .padding(.horizontal, 12)
        .frame(height: FloatingRackGeometry.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        .gesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) window. Drag to move")
    }
}
