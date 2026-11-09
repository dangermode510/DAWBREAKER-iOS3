// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The floating FX rack (2026-11-04: a resizable window that can be moved around)
//
// RACK / FX on any strip or header opens the track's Efx Rack (Audio FX only) in this window
// over the workspace. Drag the title bar to move it; drag its left, right or bottom edge, or the
// grip in its lower-right corner, to resize it. It always stays inside the workspace (between
// the top bar and the bottom bar) and never gets smaller than `minimumSize`. Where it was left
// is remembered (Session.rackWindowFrame). Dock puts the rack back in the Plug-ins window
// (Session.setRackFloating); the docked rack's bar has Float to lift it out again. ✕ closes it
// (nothing is unloaded). It follows the selected track like the docked rack.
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
    /// `minimum`: another floating window's own smallest size (the Step Sequencer window).
    static func clamp(_ r: CGRect, in bounds: CGSize, minimum minimumSize: CGSize = FloatingRackGeometry.minimumSize) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return r }
        let w = min(max(r.width, minimumSize.width), bounds.width)
        let h = min(max(r.height, minimumSize.height), bounds.height)
        let x = min(max(r.minX, 0), bounds.width - w)
        let y = min(max(r.minY, 0), bounds.height - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    enum Handle { case move, left, right, bottom, corner }

    /// A drag of `d` on `handle`, from the frame `r`, kept inside `bounds`.
    static func dragged(_ r: CGRect, handle: Handle, by d: CGSize, in bounds: CGSize, minimum minimumSize: CGSize = FloatingRackGeometry.minimumSize) -> CGRect {
        var out = r
        switch handle {
        case .move:
            out.origin.x += d.width
            out.origin.y += d.height
            return clamp(out, in: bounds, minimum: minimumSize)
        case .right:
            out.size.width = min(max(r.width + d.width, minimumSize.width), bounds.width - r.minX)
        case .bottom:
            out.size.height = min(max(r.height + d.height, minimumSize.height), bounds.height - r.minY)
        case .corner:
            out.size.width = min(max(r.width + d.width, minimumSize.width), bounds.width - r.minX)
            out.size.height = min(max(r.height + d.height, minimumSize.height), bounds.height - r.minY)
        case .left:
            // The right edge stays put; the left edge follows the finger.
            let right = r.maxX
            let x = min(max(r.minX + d.width, 0), right - minimumSize.width)
            out.origin.x = x
            out.size.width = right - x
        }
        return clamp(out, in: bounds, minimum: minimumSize)
    }
}

/// Draws the window when a rack is floating. Fills the workspace but takes no touches outside
/// the window itself (the layer has no background of its own).
struct FloatingRackLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        GeometryReader { geo in
            if let id = session.floatingRackID {
                // Rises into place and sinks away (UI/Motion.swift).
                FloatingRackWindow(channelID: id, bounds: geo.size)
                    .transition(.floatingWindow)
            }
        }
        .animation(Motion.window, value: session.floatingRackID)
    }
}

private struct FloatingRackWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let bounds: CGSize
    @EnvironmentObject var session: Session
    /// The frame while a move or resize is in progress (nil = the session's).
    @State private var live: CGRect? = nil
    @State private var startFrame: CGRect? = nil
    /// Where the window was before ⤢ filled the workspace (nil = not filling it).
    @State private var beforeFill: CGRect? = nil

    private var saved: CGRect {
        FloatingRackGeometry.clamp(session.rackWindowFrame ?? FloatingRackGeometry.defaultFrame(in: bounds), in: bounds)
    }

    var body: some View {
        let f = live ?? saved
        let corner: CGFloat = ShellTheme.isAlternate ? 12 : 8
        VStack(spacing: 0) {
            titleBar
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
        // Resize handles: thin strips inside the window's own edges (no part sits outside it).
        .overlay(alignment: .leading) { edgeHandle(.left).frame(width: FloatingRackGeometry.edge).padding(.top, FloatingRackGeometry.titleHeight) }
        .overlay(alignment: .trailing) { edgeHandle(.right).frame(width: FloatingRackGeometry.edge).padding(.top, FloatingRackGeometry.titleHeight) }
        .overlay(alignment: .bottom) { edgeHandle(.bottom).frame(height: FloatingRackGeometry.edge).padding(.horizontal, 30) }
        .overlay(alignment: .bottomTrailing) { cornerGrip }
        // Two-finger scroll, pinch and trackpad / mouse scrolls in here stay in here: the
        // arrangement behind never moves with them (UI/GestureShield.swift).
        .shieldsGestures()
        // The window's shade is drawn by a shape behind it (one pass). A .shadow on the window
        // itself drew the whole live face (meters, screens, step lights) off screen again on every
        // change while music played.
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(paletteWatch.popover.shadow(.drop(color: .black.opacity(0.5), radius: 18, x: 0, y: 8)))
            .allowsHitTesting(false))
        .position(x: f.midX, y: f.midY)
        .onChange(of: bounds) { _ in
            // Rotation or a panel opening: keep the window on screen.
            if let r = session.rackWindowFrame {
                let c = FloatingRackGeometry.clamp(r, in: bounds)
                if c != r { session.rackWindowFrame = c }
            }
        }
    }

    private var title: String {
        guard let t = session.project.track(channelID) else { return "FX Rack" }
        return "EFX RACK \(t.rack.loadedCount)/\(Rack.slotCount) · \(t.name)"
    }

    private var titleBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
            Spacer(minLength: 8)
            // ⤢: the window fills the workspace; again puts it back (the docked rack's ≡).
            Button {
                if let back = beforeFill {
                    session.rackWindowFrame = FloatingRackGeometry.clamp(back, in: bounds)
                    beforeFill = nil
                } else {
                    beforeFill = saved
                    session.rackWindowFrame = CGRect(origin: .zero, size: bounds)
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
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 11, weight: .bold))
                .foregroundStyle(paletteWatch.textSecondary)
                .padding(6)
                .neuRaised(paletteWatch.control, corner: 5, depth: 1.5)
                .padding(4)
        }
        .frame(width: 40, height: 40)
        .contentShape(Rectangle())
        .gesture(drag(.corner))
        .accessibilityLabel("Resize the rack window")
    }

    private func drag(_ h: FloatingRackGeometry.Handle) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { g in
                let start = startFrame ?? saved
                if startFrame == nil { startFrame = start }
                live = FloatingRackGeometry.dragged(start, handle: h, by: g.translation, in: bounds)
            }
            .onEnded { _ in
                if let l = live { session.rackWindowFrame = l; beforeFill = nil }
                live = nil
                startFrame = nil
            }
    }
}
