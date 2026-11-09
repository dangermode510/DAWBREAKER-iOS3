// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Plug-in windows: floating, tiling, tucked to the sides (2026-11-08)
//
// Every plug-in opens in its own window over the workspace (Model/Session+PluginWindows.swift),
// the same kind of window as the Efx Rack and Step Sequencer windows: drag the title bar to
// move it; drag its left, right or bottom edge, or the grip in its lower-right corner, to
// resize it. Windows nobody moved share a grid (Model/PluginWindowLayout.swift): side by side,
// 2 × 2 with four open, 3 × 3, 4 × 4…, MIDI FX on the left, Audio FX on the right.
//
//   bar      ▦ TILE puts every window back in the grid · HIDE tucks every window to the sides ·
//            ⤢ fills the screen with this plug-in · ✕ closes this window (nothing is unloaded).
//   tucked   Each window is a slim tab on the screen's edge (MIDI FX and instruments left,
//            Audio FX right); tap one, swipe down with three fingers (Shift-V hides them with every other window) and they
//            come back where they were. A tucked window draws nothing but its tab.
//   swipe    Three fingers down on the screen shows / hides them (no three-finger up: iPadOS
//            closes the app with it)
//            (PluginWindowSwipeHost below). See docs/STATUS.md for the trackpad.
//
// Built-in faces are laid out at least the Plug-ins dock's size and scaled down uniformly to
// fit a smaller window (never stretched); 500-series modules fit themselves; AUv3 views size
// themselves. The resize handles sit in the window's own margin, never over the face.
// While a move or resize is in progress only that window redraws; the session gets the new
// frame once, when the finger lifts.

/// Draws the open plug-in windows (or their tabs). Fills the workspace but takes no touches
/// outside the windows and tabs themselves (the layer has no background of its own).
struct FloatingPluginLayer: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.structureVersion
        GeometryReader { geo in
            let layout = session.pluginWindowLayout(in: geo.size)
            if session.pluginWindowsTucked && session.pluginTabsHidden {
                // Shift-V: nothing but the arrangement, not even the tabs.
                EmptyView()
            } else if session.pluginWindowsTucked {
                let sideOf: (UUID) -> PluginWindowSide = { session.pluginWindowKind($0)?.side ?? .right }
                let left = PluginWindowLayout.tabs(order: layout.order, side: .left, sideOf: sideOf, in: geo.size)
                let right = PluginWindowLayout.tabs(order: layout.order, side: .right, sideOf: sideOf, in: geo.size)
                ForEach(layout.order, id: \.self) { id in
                    if let r = left[id] ?? right[id], let kind = session.pluginWindowKind(id) {
                        PluginWindowTab(instanceID: id, kind: kind, rect: r)
                            .transition(.panel(from: kind.side == .left ? .leading : .trailing).combined(with: .opacity))
                    }
                }
            } else {
                // Drawn back to front: the last opened (or last tapped) window is on top.
                ForEach(session.openPluginWindows.filter { layout.frames[$0] != nil }, id: \.self) { id in
                    if let f = layout.frames[id], let kind = session.pluginWindowKind(id) {
                        FloatingPluginWindow(instanceID: id, kind: kind, frame: f, bounds: geo.size,
                                             front: id == session.openPluginWindows.last)
                            // Rises into place on open (UI/Motion.swift); slides off to its side
                            // (where its tab goes) on close or tuck.
                            .transition(.asymmetric(insertion: .floatingWindow,
                                                    removal: Motion.reduced ? .opacity : .move(edge: kind.side == .left ? .leading : .trailing).combined(with: .opacity)))
                    }
                }
            }
        }
        .animation(Motion.window, value: session.pluginWindowsTucked)
        .animation(Motion.window, value: session.pluginTabsHidden)
        .animation(Motion.window, value: session.openPluginWindows)
        .animation(Motion.window, value: session.pluginWindowFrames)
    }
}

extension PluginWindowKind {
    /// The kind's colour, as on Quick Track's cards and the mixer's slots.
    var tint: Color {
        switch self {
        case .midiFX: return PluginSlotKind.midiFX.tint
        case .instrument: return PluginSlotKind.instrument.tint
        case .audioFX: return PluginSlotKind.audioFX.tint
        }
    }
}

private struct FloatingPluginWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    let kind: PluginWindowKind
    let frame: CGRect
    let bounds: CGSize
    let front: Bool
    @EnvironmentObject var session: Session
    /// The frame while a move or resize is in progress (nil = the layout's).
    @State private var live: CGRect? = nil
    @State private var startFrame: CGRect? = nil
    /// This window's gesture shield: scrolls inside it never move the arrangement behind.
    @State private var shieldID = UUID()

    private typealias L = PluginWindowLayout

    var body: some View {
        let f = live ?? frame
        let corner: CGFloat = ShellTheme.isAlternate ? 12 : 8
        VStack(spacing: 0) {
            titleBar
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped().dawMenuClip().contentShape(Rectangle())
                // The resize handles' margin: they never sit over the face.
                .padding(.horizontal, L.edge)
                .padding(.bottom, L.edge)
        }
        .frame(width: f.width, height: f.height)
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(paletteWatch.popover))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(front ? kind.tint.opacity(0.9) : paletteWatch.highlight, lineWidth: front ? 1.5 : 1)
            .allowsHitTesting(false))
        .overlay(alignment: .leading) { edgeHandle(.left).frame(width: L.edge).padding(.top, L.titleHeight) }
        .overlay(alignment: .trailing) { edgeHandle(.right).frame(width: L.edge).padding(.top, L.titleHeight) }
        .overlay(alignment: .bottom) { edgeHandle(.bottom).frame(height: L.edge).padding(.horizontal, 30) }
        .overlay(alignment: .bottomTrailing) { cornerGrip }
        .shieldsGestures(id: shieldID)
        // The window's shade is drawn by a shape behind it (one pass). A .shadow on the window
        // itself drew the whole live face (meters, screens, step lights) off screen again on every
        // change while music played.
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(paletteWatch.popover.shadow(.drop(color: .black.opacity(front ? 0.5 : 0.3), radius: front ? 18 : 10, x: 0, y: 6)))
            .allowsHitTesting(false))
        // A touch anywhere on a back window brings it forward (the face still gets the touch).
        .simultaneousGesture(TapGesture().onEnded { session.bringPluginWindowToFront(instanceID) })
        .position(x: f.midX, y: f.midY)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var content: some View {
        if session.pluginWindowFullScreen && session.fullScreenPluginWindow == instanceID {
            // Showing full screen (an AUv3's view can only be in one place); this window keeps its place.
            VStack(spacing: 10) {
                Text("PLUG-IN IS FULL SCREEN").font(Hardware.label(11)).foregroundStyle(Hardware.amberInk)
                HardwareKey(title: "BRING IT BACK HERE", icon: "arrow.down.right.and.arrow.up.left", height: 30) {
                    session.togglePluginWindowFullScreen()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Hardware.surround)
        } else {
            PluginWindowView(instanceID: instanceID, chrome: .floating).id(instanceID)
                // Off: the face stays usable, dimmed so it reads as out of the sound.
                .opacity(session.pluginIsOn(instanceID) == false ? 0.55 : 1)
                .environment(\.floatingWindowShield, shieldID)
        }
    }

    private var titleBar: some View {
        HStack(spacing: 6) {
            Capsule().fill(kind.tint).frame(width: 4, height: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(session.pluginWindowTitle(instanceID))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
                Text(kind.label).font(.system(size: 8, weight: .bold)).kerning(0.6).foregroundStyle(kind.tint).lineLimit(1)
            }
            Spacer(minLength: 4)
            PluginPowerKey(instanceID: instanceID, tint: kind.tint, wide: (live ?? frame).width >= 520)
            if session.isTune(instanceID) {
                // TUNE: its NOTES page (the track's recordings as notes) ⇄ its face.
                let notes = session.tuneNotesPages.contains(instanceID)
                barKey(icon: notes ? "slider.vertical.3" : "pianokeys", title: notes ? "FACE" : "NOTES",
                       label: notes ? "Show TUNE's face" : "Show the notes of this track's recordings", alwaysTitled: true) {
                    session.toggleTuneNotes(instanceID)
                }
                TuneLatencyMenu(instanceID: instanceID)
            }
            // Save Preset… and this plug-in's saved presets (UI/LibraryPages.swift).
            PluginPresetKey(instanceID: instanceID) {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .bold))
                    if (live ?? frame).width >= 520 { Text("PRESET").font(.system(size: 10, weight: .bold)) }
                }
                .foregroundStyle(paletteWatch.textPrimary)
                .padding(.horizontal, 8).frame(minWidth: 32).frame(height: 24)
                .background(PaletteRaised(corner: 5))
                .contentShape(Rectangle().inset(by: -4))
            }
            .fixedSize()
            .accessibilityLabel("Presets for this plug-in")
            barKey(icon: "square.grid.2x2", title: "TILE", label: "Arrange every plug-in window in the grid") { session.tilePluginWindows() }
            barKey(icon: "arrow.left.and.right", title: "HIDE", label: "Tuck every plug-in window to the sides") { session.tuckPluginWindows() }
            barKey(icon: "arrow.up.left.and.arrow.down.right", title: nil, label: "Full screen") { session.togglePluginWindowFullScreen(instanceID) }
            barKey(icon: "xmark", title: nil, label: "Close this plug-in window") { session.closePluginWindow(instanceID) }
        }
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(height: L.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        .gesture(drag(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(session.pluginWindowTitle(instanceID)) window. Drag to move")
    }

    /// A bar key: an icon (and a short word while the window is wide enough for it).
    private func barKey(icon: String, title: String?, label: String, alwaysTitled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                if let title, alwaysTitled || (live ?? frame).width >= 520 { Text(title).font(.system(size: 10, weight: .bold)) }
            }
            .foregroundStyle(paletteWatch.textPrimary)
            .padding(.horizontal, 8).frame(minWidth: 32).frame(height: 24)
            .background(PaletteRaised(corner: 5))
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(label)
    }

    private func edgeHandle(_ h: L.Handle) -> some View {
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
                .padding(2)
        }
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
        .gesture(drag(.corner))
        .accessibilityLabel("Resize the plug-in window")
    }

    private func drag(_ h: L.Handle) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { g in
                let start = startFrame ?? frame
                if startFrame == nil { startFrame = start; session.bringPluginWindowToFront(instanceID) }
                live = L.dragged(start, handle: h, by: g.translation, in: bounds)
            }
            .onEnded { _ in
                if let l = live { session.setPluginWindowFrame(instanceID, l) }
                live = nil
                startFrame = nil
            }
    }
}

/// A tucked window: a slim tab on the screen's edge with the plug-in's name. A tap brings
/// every window back where it was.
private struct PluginWindowTab: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    let kind: PluginWindowKind
    let rect: CGRect
    @EnvironmentObject var session: Session
    @State private var shieldID = UUID()

    var body: some View {
        let left = kind.side == .left
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        Button { session.showPluginWindows() } label: {
            ZStack {
                shape.fill(paletteWatch.popover)
                shape.strokeBorder(kind.tint.opacity(0.85), lineWidth: 1)
                Text(session.pluginWindowTitle(instanceID))
                    .font(.system(size: 9, weight: .bold)).kerning(0.5)
                    .foregroundStyle(session.pluginIsOn(instanceID) == false ? paletteWatch.textSecondary : paletteWatch.textPrimary)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(width: max(10, rect.height - 14))
                    .rotationEffect(.degrees(left ? 90 : -90))
                    .fixedSize()
                    .frame(width: rect.width, height: rect.height)
                    .clipped()
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .shieldsGestures(id: shieldID)
        .shadow(color: .black.opacity(0.35), radius: 6, x: left ? 2 : -2, y: 0)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityLabel("\(session.pluginWindowTitle(instanceID)), tucked. Show the plug-in windows")
    }
}

/// ⏻ ON / OFF on a plug-in window's bar (and the full-screen title row): turns the plug-in
/// out of the sound and back in (Audio FX and MIDI FX bypass, instrument off), one undo step.
/// Lit in the kind's colour while on.
struct PluginPowerKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    let tint: Color
    var wide = true
    var height: CGFloat = 24
    @EnvironmentObject var session: Session

    var body: some View {
        let on = session.pluginIsOn(instanceID) ?? true
        Button { session.togglePluginOn(instanceID) } label: {
            HStack(spacing: 4) {
                Image(systemName: "power").font(.system(size: 11, weight: .heavy))
                if wide { Text(on ? "ON" : "OFF").font(.system(size: 10, weight: .bold)) }
            }
            .foregroundStyle(on ? Color.white : paletteWatch.textSecondary)
            .padding(.horizontal, 8).frame(minWidth: 32).frame(height: height)
            .background(PaletteRaised(corner: 5, pressed: on, lit: on ? tint : nil))
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(on ? "Turn the plug-in off" : "Turn the plug-in on")
    }
}

// MARK: - Three-finger swipe (on the screen)

/// Puts one three-finger pan on the app's window: swipe DOWN shows / hides the plug-in windows
/// (tucks them to the sides or brings them back). Swipe up does nothing in the app: iPadOS
/// closes the app with it. It never takes touches from anything (simultaneous,
/// cancels nothing); one- and two-finger gestures never reach it. iPadOS keeps three-finger
/// TRACKPAD swipes for itself (Home, App Switcher, switching apps) and sends apps none, so
/// on a trackpad the same jobs are the HIDE key / tabs (and Shift-V, which hides every window).
struct PluginWindowSwipeHost: UIViewRepresentable {
    let session: Session

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.session = session
        return v
    }
    func updateUIView(_ v: HostView, context: Context) { v.session = session }

    final class HostView: UIView, UIGestureRecognizerDelegate {
        weak var session: Session?
        private weak var pan: UIPanGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let w = window, pan?.view !== w else { return }
            if let old = pan, let v = old.view { v.removeGestureRecognizer(old) }
            let p = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
            p.minimumNumberOfTouches = 3
            p.maximumNumberOfTouches = 3
            p.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            p.cancelsTouchesInView = false
            p.delaysTouchesBegan = false
            p.delaysTouchesEnded = false
            p.delegate = self
            w.addGestureRecognizer(p)
            pan = p
        }

        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }

        @objc private func swiped(_ g: UIPanGestureRecognizer) {
            guard g.state == .ended, let session else { return }
            let t = g.translation(in: g.view)
            if let s = PluginWindowLayout.swipe(translation: CGSize(width: t.x, height: t.y)) {
                session.pluginWindowSwipe(s)
            }
        }
    }
}

/// TUNE's LATENCY: AUTO (low latency while its track is monitored with Low Latency Mode on),
/// LOW (always), STUDIO (the smoother grain shifter, about 10 ms behind). On TUNE's window bar,
/// beside NOTES; the 500-series face is not changed.
struct TuneLatencyMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let instanceID: UUID
    @EnvironmentObject var session: Session

    var body: some View {
        let choice = session.tuneLatency(instanceID)
        Menu {
            Picker("Latency", selection: Binding(get: { choice }, set: { session.setTuneLatency(instanceID, $0) })) {
                Text("Auto: low while monitoring").tag(0)
                Text("Low latency (live vocals)").tag(1)
                Text("Studio (smoothest)").tag(2)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "bolt.fill").font(.system(size: 10, weight: .bold))
                Text("LAT \(TuneModule.latencyNames[min(max(choice, 0), 2)])").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(choice == 1 ? paletteWatch.accent : paletteWatch.textPrimary)
            .padding(.horizontal, 8).frame(minWidth: 32).frame(height: 24)
            .background(PaletteRaised(corner: 5))
            .contentShape(Rectangle().inset(by: -4))
        }
        .fixedSize()
        .accessibilityLabel("TUNE latency: \(TuneModule.latencyNames[min(max(choice, 0), 2)])")
    }
}
