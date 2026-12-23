// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Moving and resizing a floating window (one copy for every floating window)
//
// The plug-in windows, the Efx Rack window, the Step Sequencer window and the piano roll's
// Strum & Expression window all move and resize the same way: drag the title bar to move (a
// plug-in window's whole bar, its keys included, and a native face's own top bar too);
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

/// A window move is under way or has just ended. A drag that starts on a bar key moves the window
/// with the key under the finger, so the key would act as the finger lifts: keys ask here first.
enum WindowMoveLatch {
    private static var active = false
    private static var endedAt: TimeInterval = 0
    /// A move that went further than a tap's wobble.
    static func moving() { active = true }
    static func stopped() {
        if active { endedAt = ProcessInfo.processInfo.systemUptime }
        active = false
    }
    /// True while a move runs and for a moment after it.
    static var justMoved: Bool { active || ProcessInfo.processInfo.systemUptime - endedAt < 0.3 }
}

/// The floating window's move, for a face that moves its window from its own top bar
/// (UI/NativeFaceView.swift).
private struct WindowMoverKey: EnvironmentKey { static let defaultValue: WindowMover? = nil }
extension EnvironmentValues {
    var windowMover: WindowMover? {
        get { self[WindowMoverKey.self] }
        set { self[WindowMoverKey.self] = newValue }
    }
}

/// Hands a window's title bar the move drag (`.gesture(mover.gesture(.move))`).
struct WindowMover {
    /// A step: the handle, the whole distance since the press and where the press began.
    let changed: (WindowFrames.Handle, CGSize, CGPoint) -> Void
    let ended: () -> Void
    /// The window's press gate: a trackpad scroll over the title bar or an edge never moves or
    /// resizes the window (UI/ToolCursor.swift).
    let gate: PressGate

    func gesture(_ h: WindowFrames.Handle) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { g in guard gate.admit(g.startLocation) else { return }; changed(h, g.translation, g.startLocation) }
            .onEnded { g in guard gate.end(g.startLocation) else { return }; ended() }
    }
}

/// A floating window placed at `frame` (or the live frame while a finger drags), with its edge
/// handles and corner grip. `window` draws the window at the frame it is given (its own size,
/// background and shade); this adds the handles and puts it in place.
struct FloatingWindowFrame<Window: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The owner's frame (already kept inside the workspace).
    let frame: CGRect
    let handles: WindowHandles
    /// A drag of the handle by a distance from a start frame: the owner's rules (minimum, limits).
    let dragged: (CGRect, WindowFrames.Handle, CGSize) -> CGRect
    /// The finger lifted: the frame to keep.
    let ended: (CGRect) -> Void
    @ViewBuilder let window: (CGRect, WindowMover) -> Window

    @State private var live: CGRect? = nil
    @State private var start: CGRect? = nil
    /// Where the press that set `start` began: a new press point is a new drag, even when
    /// SwiftUI cancelled the last one without an end (it starts from the frame on screen).
    @State private var pressAt: CGPoint? = nil
    @State private var pressGate = PressGate()

    var body: some View {
        let f = live ?? frame
        let h = handles
        window(f, mover)
            .overlay(alignment: .leading) { edgeHandle(.left).frame(width: h.edge).padding(.top, h.titleHeight) }
            .overlay(alignment: .trailing) { edgeHandle(.right).frame(width: h.edge).padding(.top, h.titleHeight) }
            .overlay(alignment: .bottom) { edgeHandle(.bottom).frame(height: h.bottom).padding(.horizontal, 30) }
            .overlay(alignment: .bottomTrailing) { cornerGrip }
            .position(x: f.midX, y: f.midY)
    }

    private var mover: WindowMover {
        WindowMover(changed: { handle, d, at in
            if pressAt != at || start == nil {
                pressAt = at
                start = live ?? frame
            }
            if handle == .move && d.width * d.width + d.height * d.height > 36 { WindowMoveLatch.moving() }
            let next = dragged(start ?? frame, handle, d)
            if next != live { live = next }
        }, ended: {
            WindowMoveLatch.stopped()
            if let l = live { ended(l) }
            live = nil
            start = nil
            pressAt = nil
        }, gate: pressGate)
    }

    private func edgeHandle(_ handle: WindowFrames.Handle) -> some View {
        // The grab reaches a little past the window's edge (outward only, never over the face
        // or toward the title bar), so a pointer resting on the edge line itself takes it.
        let r = Self.pointerReach
        return Color.clear
            .contentShape(OutsetRect(left: handle == .left ? r : 0, right: handle == .right ? r : 0,
                                     bottom: handle == .bottom ? r : 0))
            // Trackpad / mouse: the resize pointer along the edge's drag (Intelligent Cursor).
            .cursorZone(handle == .bottom ? .resizeV : .resizeH, level: CursorLevel.window)
            .gesture(mover.gesture(handle))
            .accessibilityHidden(true)
    }

    /// How far past the window's edge its handles still take a press.
    static var pointerReach: CGFloat { WindowStack.edgeReach }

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
        .contentShape(OutsetRect(right: Self.pointerReach, bottom: Self.pointerReach))
        .cursorZone(.windowResize, level: CursorLevel.window)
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

/// A rectangle grown outward on the sides given: a handle's hit area reaching past its
/// window's edge.
struct OutsetRect: Shape {
    var left: CGFloat = 0
    var right: CGFloat = 0
    var bottom: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX - left, y: rect.minY, width: rect.width + left + right, height: rect.height + bottom))
    }
}
