// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Moving and resizing a floating window (one copy for every floating window)
//
// The plug-in windows, the Efx Rack window, the Step Sequencer window and the piano roll's
// Strum & Expression window all move and resize the same way: drag the title bar to move;
// drag the left, right or bottom edge, or the grip in the lower-right corner, to resize. The
// frame rules (inside the workspace, never under a minimum) are `WindowFrames` in
// Model/PluginWindowLayout.swift; this file is the touch side.
//
// While a move or resize is in progress only the window redraws (the live frame is local state);
// the owner gets the new frame once, when the finger lifts. The handles are thin strips inside
// the window's own edges (each window keeps a margin there so they never cover a control).

/// Where a window's handles sit and how its corner grip looks.
struct WindowHandles {
    /// The title bar: the side handles start under it, so the bar's keys stay tappable.
    var titleHeight: CGFloat
    /// The side handles' width.
    var edge: CGFloat
    /// The bottom handle's height (and the compact grip's).
    var bottom: CGFloat
    var grip: WindowGrip
    /// Read by VoiceOver on the grip ("Resize the … window").
    var name: String
}

/// The corner grip's look: a soft raised key (the soft-shell windows), a small filled key in the
/// bottom margin (the Step Sequencer) or a bare mark (the plug-in windows, over a face's margin).
enum WindowGrip { case soft, key, mark }

/// Hands a window's title bar the move drag (`.gesture(mover.gesture(.move))`).
struct WindowMover {
    let changed: (WindowFrames.Handle, CGSize) -> Void
    let ended: () -> Void

    func gesture(_ h: WindowFrames.Handle) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { changed(h, $0.translation) }
            .onEnded { _ in ended() }
    }
}

/// A floating window placed at `frame` (or the live frame while a finger drags), with its edge
/// handles and corner grip. `window` draws the window at the frame it is given (its own size,
/// background and shade); this adds the handles and puts it in place.
struct FloatingWindowFrame<Window: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The owner's frame (already kept inside the workspace).
    let frame: CGRect
    /// Its tile above the open editor (Model/Session+EditorTiles.swift): while set the window
    /// sits there, with no handles, and can't be moved or resized by hand.
    var tile: CGRect? = nil
    let handles: WindowHandles
    /// A drag of the handle by a distance from a start frame: the owner's rules (minimum, limits).
    let dragged: (CGRect, WindowFrames.Handle, CGSize) -> CGRect
    /// A move or resize started (the plug-in windows come to the front).
    var began: () -> Void = {}
    /// The finger lifted: the frame to keep.
    let ended: (CGRect) -> Void
    @ViewBuilder let window: (CGRect, WindowMover) -> Window

    @State private var live: CGRect? = nil
    @State private var start: CGRect? = nil

    var body: some View {
        let f = tile ?? live ?? frame
        let h = handles
        let free = tile == nil
        window(f, mover)
            .overlay(alignment: .leading) { if free { edgeHandle(.left).frame(width: h.edge).padding(.top, h.titleHeight) } }
            .overlay(alignment: .trailing) { if free { edgeHandle(.right).frame(width: h.edge).padding(.top, h.titleHeight) } }
            .overlay(alignment: .bottom) { if free { edgeHandle(.bottom).frame(height: h.bottom).padding(.horizontal, 30) } }
            .overlay(alignment: .bottomTrailing) { if free { cornerGrip } }
            .position(x: f.midX, y: f.midY)
    }

    private var mover: WindowMover {
        WindowMover(changed: { handle, d in
            guard tile == nil else { return }       // tiled above the editor: stays put
            let s = start ?? frame
            if start == nil { start = s; began() }
            live = dragged(s, handle, d)
        }, ended: {
            if let l = live { ended(l) }
            live = nil
            start = nil
        })
    }

    private func edgeHandle(_ handle: WindowFrames.Handle) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(mover.gesture(handle))
            .accessibilityHidden(true)
    }

    private var cornerGrip: some View {
        let icon = Image(systemName: "arrow.up.left.and.arrow.down.right")
        return ZStack(alignment: .bottomTrailing) {
            Color.clear
            switch handles.grip {
            case .soft:
                icon.font(.system(size: 11, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
                    .padding(6)
                    .neuRaised(paletteWatch.control, corner: 5, depth: 1.5)
                    .padding(4)
            case .key:
                icon.font(.system(size: 9, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
                    .frame(width: 18, height: 18)
                    .background(RoundedRectangle(cornerRadius: 4).fill(paletteWatch.control.opacity(0.9)))
                    .padding(3)
            case .mark:
                icon.font(.system(size: 9, weight: .bold)).foregroundStyle(paletteWatch.textSecondary)
                    .padding(2)
            }
        }
        .frame(width: gripSize.width, height: gripSize.height)
        .contentShape(Rectangle())
        .gesture(mover.gesture(.corner))
        .accessibilityLabel("Resize the \(handles.name) window")
    }

    private var gripSize: CGSize {
        switch handles.grip {
        case .soft: return CGSize(width: 40, height: 40)
        case .key: return CGSize(width: 30, height: handles.bottom)     // only as tall as the bottom margin
        case .mark: return CGSize(width: 24, height: 24)
        }
    }
}
