// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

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
//            Audio FX right); tap one and they come back where they were (Shift-V hides them
//            with every other window). A tucked window draws nothing but its tab.
//
// Only the focused track's windows show; another track's wait, put away, until it is focused
// again (Model/Session+TrackWindows.swift).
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
            windows(in: geo.size)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                // A side panel or bottom dock opening or closing: the grid glides into the room left.
                .motion(.window, value: session.floatingRoom(in: geo.size))
        }
        .motion(.window, open: !session.pluginWindowsTucked)
        .motion(.window, open: !session.popUpsHidden)
        .motion(.window, value: session.openPluginWindows)
        .motion(.window, value: session.windowTrackID)
        .motion(.window, value: session.pluginWindowFrames)
    }

    @ViewBuilder
    private func windows(in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            if session.popUpsHidden {
                // Shift-V: hide the floating plug-ins and tabs, without laying them out.
                EmptyView()
            } else if session.pluginWindowsTucked {
                let layout = session.pluginWindowLayout(in: size)
                let sideOf: (UUID) -> PluginWindowSide = { session.pluginWindowKind($0)?.side ?? .right }
                let left = PluginWindowLayout.tabs(order: layout.order, side: .left, sideOf: sideOf, in: size)
                let right = PluginWindowLayout.tabs(order: layout.order, side: .right, sideOf: sideOf, in: size)
                ForEach(layout.order, id: \.self) { id in
                    if let r = left[id] ?? right[id], let kind = session.pluginWindowKind(id) {
                        PluginWindowTab(instanceID: id, kind: kind, rect: r)
                            .transition(.panel(from: kind.side == .left ? .leading : .trailing).combined(with: .opacity))
                    }
                }
            } else {
                // The focused track's windows, drawn back to front: the last opened (or last
                // pressed) window is on top. Another track's windows wait, put away. The front
                // one's rim lights only while no other pop-up window was pressed over it.
                let layout = session.pluginWindowLayout(in: size)
                let shown = session.shownPluginWindows
                let inFront = session.pluginWindowsInFront
                ForEach(shown, id: \.self) { id in
                    if let f = layout.frames[id], let kind = session.pluginWindowKind(id) {
                        FloatingPluginWindow(instanceID: id, kind: kind, frame: f, bounds: size,
                                             front: inFront && id == shown.last)
                            // Rises into place on open (UI/Motion.swift); slides off to its side
                            // (where its tab goes) on close, tuck or hide.
                            .transition(.popUpWindow(edge: kind.side == .left ? .leading : .trailing))
                    }
                }
            }
        }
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
    /// This window's gesture shield: scrolls inside it never move the arrangement behind.
    @State private var shieldID = UUID()

    private typealias L = PluginWindowLayout

    var body: some View {
        let plate = session.pluginPlate(instanceID)
        FloatingWindowFrame(frame: frame,
                            handles: WindowHandles(titleHeight: L.titleHeight, edge: L.edge, bottom: L.edge, grip: .mark, name: "plug-in"),
                            dragged: { L.dragged($0, handle: $1, by: $2, in: bounds, plate: plate) },
                            ended: { session.setPluginWindowFrame(instanceID, $0) }) { f, mover in
            window(f, mover)
        }
    }

    private func window(_ f: CGRect, _ mover: WindowMover) -> some View {
        let corner: CGFloat = 12
        let wide = f.width >= (session.hasSidechainBarKey(instanceID) ? 650 : 520)
        // A faceplate fills its window to the edge (the handles lie over the plate's rim).
        let margin = session.pluginPlate(instanceID) == nil ? L.edge : 0
        return VStack(spacing: 0) {
            // A suite face (FINISHER, STEREO SPREAD) and Q-Sampler draw their own header: power,
            // presets, A / B, undo, their options (Tile, Hide, Full Screen) and ✕; its top moves
            // the window.
            if !Self.faceOwnsHeader(session.pluginWindowTitle(instanceID)) {
                titleBar(wide: wide, mover)
            }
            content(mover)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped().dawMenuClip().contentShape(Rectangle())
                // The resize handles' margin: they never sit over the face.
                .padding(.horizontal, margin)
                .padding(.bottom, margin)
        }
        .frame(width: f.width, height: f.height)
        .windowBody(corner: corner)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(front ? kind.tint.opacity(0.9) : paletteWatch.highlight, lineWidth: front ? 1.5 : 1)
            .allowsHitTesting(false))
        .shieldsGestures(id: shieldID)
        // Any press on it (bar, face, edge) brings it to the front (UI/FloatingWindowStack.swift).
        .floatingWindow(.plugin(instanceID))
        // The window's shade is drawn by a shape behind it (one pass). A .shadow on the window
        // itself drew the whole live face (meters, screens, step lights) off screen again on every
        // change while music played.
        .windowShade(corner: corner, opacity: front ? 0.5 : 0.3, radius: front ? 18 : 10, y: 6)
        .accessibilityElement(children: .contain)
    }

    static func faceOwnsHeader(_ title: String) -> Bool {
        NativeFaces.ownsHeader(title) || QuickSamplerFace.ownsHeader(title)
    }

    @ViewBuilder private func content(_ mover: WindowMover) -> some View {
        if session.pluginWindowFullScreen && session.fullScreenPluginWindow == instanceID {
            // Showing full screen (an AUv3's view can only be in one place); this window keeps its place.
            VStack(spacing: 10) {
                Text("PLUG-IN IS FULL SCREEN").font(Hardware.label(11)).foregroundStyle(Hardware.amberInk)
                HardwareKey(title: "BRING IT BACK HERE", icon: "arrow.down.right.and.arrow.up.left", height: 30) {
                    session.togglePluginWindowFullScreen()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Hardware.windowContent)
        } else {
            PluginWindowView(instanceID: instanceID, chrome: .floating).id(instanceID)
                // Off: the face stays usable, dimmed so it reads as out of the sound.
                .opacity(session.pluginIsOn(instanceID) == false ? 0.55 : 1)
                .environment(\.floatingWindowShield, shieldID)
                // A native face's own top bar moves the window too.
                .environment(\.windowMover, mover)
        }
    }

    private func titleBar(wide: Bool, _ mover: WindowMover) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(kind.tint).frame(width: 4, height: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(session.pluginWindowTitle(instanceID))
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(paletteWatch.textPrimary).lineLimit(1)
                Text(kind.label).font(.system(size: ShellType.floor, weight: .bold)).kerning(0.6).foregroundStyle(kind.tint).lineLimit(1)
            }
            // ?: what this plug-in does and how to use it (Model/PluginHelp.swift).
            HelpButton(name: session.pluginWindowTitle(instanceID)) { [session, instanceID] in
                session.pluginSource(instance: instanceID).map { PluginHelp.tip($0.0, kind: $0.1) }
                    ?? HelpTip(title: "Plug-in", text: "This plug-in is no longer on a track.")
            }
            Spacer(minLength: 4)
            PluginPowerKey(instanceID: instanceID, tint: kind.tint, wide: wide)
            if !wide {
                compactMenu
            } else {
                if session.hasNotesBarKey(instanceID) {
                    // TUNE: the NOTES page (the track's recordings as notes) ⇄ the face. PITCHLINE edits
                    // them on its face's own screen.
                    let notes = session.showsTuneNotes(instanceID)
                    barKey(icon: notes ? "slider.vertical.3" : "pianokeys", title: notes ? "FACE" : "NOTES",
                           label: notes ? "Show the plug-in's face" : "Show the notes of this track's recordings", alwaysTitled: true, wide: wide) {
                        session.toggleTuneNotes(instanceID)
                    }
                    if session.isTune(instanceID) { TuneLatencyMenu(instanceID: instanceID) }
                }
                if session.auv3Unit(instanceID) != nil && !session.auv3WithoutView.contains(instanceID) {
                    // The View: the plug-in's own Editor or the host's generic Controls.
                    let controls = session.pluginControlsView.contains(instanceID)
                    barKey(icon: controls ? "rectangle.on.rectangle" : "slider.vertical.3", title: controls ? "EDITOR" : "CONTROLS",
                           label: controls ? "Show the plug-in's own view" : "Show every parameter as controls", wide: wide) {
                        session.togglePluginControlsView(instanceID)
                    }
                }
                // A/B and Compare with Opened (Model/PluginCompare.swift).
                PluginCompareKey(instanceID: instanceID, tint: kind.tint)
                // Save Preset… and this plug-in's saved presets (UI/LibraryPages.swift).
                PluginPresetKey(instanceID: instanceID) {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 11, weight: .bold))
                        if wide { Text("PRESET").font(.system(size: 10, weight: .bold)) }
                    }
                    .foregroundStyle(paletteWatch.textPrimary)
                    .padding(.horizontal, 8).frame(minWidth: 32).frame(height: 24)
                    .background(PaletteRaised(corner: 5))
                    .contentShape(Rectangle().inset(by: -4))
                }
                .fixedSize()
                .accessibilityLabel("Presets for this plug-in")
                barKey(icon: "square.grid.2x2", title: "TILE", label: "Arrange every plug-in window in the grid", wide: wide) { session.tilePluginWindows() }
                barKey(icon: "arrow.left.and.right", title: "HIDE", label: "Tuck every plug-in window to the sides", wide: wide) { session.tuckPluginWindows() }
            }
            if session.hasSidechainBarKey(instanceID) {
                PluginSidechainKey(instanceID: instanceID, compact: !wide)
            }
            barKey(icon: "arrow.up.left.and.arrow.down.right", title: nil, label: "Full screen", wide: wide) { session.togglePluginWindowFullScreen(instanceID) }
            barKey(icon: "xmark", title: nil, label: "Close this plug-in window", wide: wide) { session.closePluginWindow(instanceID) }
        }
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(height: L.titleHeight)
        .background(NeuBar(fill: paletteWatch.panel))
        .contentShape(Rectangle())
        // The whole bar moves the window, a drag that starts on one of its keys too (the key
        // then doesn't act: WindowMoveLatch); a tap on a key still presses it.
        .simultaneousGesture(mover.gesture(.move))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(session.pluginWindowTitle(instanceID)) window. Drag to move")
    }

    /// In a narrow tile, a single overflow keeps every command reachable while power,
    /// expand and close remain pinned. Avoid a scrolling title bar competing with window drag.
    private var compactMenu: some View {
        Menu {
            if session.hasNotesBarKey(instanceID) {
                Button(session.showsTuneNotes(instanceID) ? "Show Face" : "Show Notes") {
                    session.toggleTuneNotes(instanceID)
                }
                if session.isTune(instanceID) { TuneLatencyMenu(instanceID: instanceID) }
            }
            if session.auv3Unit(instanceID) != nil && !session.auv3WithoutView.contains(instanceID) {
                Button(session.pluginControlsView.contains(instanceID) ? "Show Editor" : "Show Controls") {
                    session.togglePluginControlsView(instanceID)
                }
            }
            Menu("Compare A/B") {
                let bank = session.pluginCompare[instanceID]
                Button(bank == nil ? "Make B (copy of A)" : "Swap to \(bank?.onB == true ? "A" : "B")") {
                    session.toggleCompareAB(instance: instanceID)
                }
                if let bank {
                    Button("Copy \(bank.playing) to \(bank.onB ? "A" : "B")") { session.copyCompareToOther(instance: instanceID) }
                }
                Button(session.comparingOpened.contains(instanceID) ? "Back to Edited" : "Compare with Opened") {
                    session.toggleCompareOpened(instance: instanceID)
                }
            }
            Menu("Presets") { PluginPresetItems(instanceID: instanceID) }
            Button("Tile Windows") { session.tilePluginWindows() }
            Button("Hide Windows") { session.tuckPluginWindows() }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold))
                .foregroundStyle(paletteWatch.textPrimary)
                .frame(width: 32, height: 24)
                .background(PaletteRaised(corner: 5))
        }
        .onAppear { AUv3PresetCatalog.shared.refreshLive(session, only: instanceID) }
        .fixedSize()
        .accessibilityLabel("More plug-in window commands")
    }

    /// A bar key: an icon (and a short word while the window is wide enough for it).
    private func barKey(icon: String, title: String?, label: String, alwaysTitled: Bool = false, wide: Bool, action: @escaping () -> Void) -> some View {
        Button { if !WindowMoveLatch.justMoved { action() } } label: {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .bold))
                if let title, alwaysTitled || wide { Text(title).font(.system(size: 10, weight: .bold)) }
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
        Button { if !WindowMoveLatch.justMoved { session.togglePluginOn(instanceID) } } label: {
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
