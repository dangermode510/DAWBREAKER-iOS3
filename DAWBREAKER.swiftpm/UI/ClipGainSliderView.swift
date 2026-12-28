// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - The Clip Gain tool's volume slider
//
// In Tracks, the selected audio clip's slider is available only while Command is held
// with the secondary Clip Gain tool (or Marquee's lower-left shortcut). The audio
// editor's explicit gain tool uses the same slider. Drag the thumb, or anywhere on the slider,
// up or down: a heavy drag
// for fine-tuning, 20 pt a dB over −48 … +24 dB (Shift: 80 pt a dB), catching at 0 dB. With several
// clips selected every one moves by the same amount, one undo step per drag. Double-tap: 0 dB.
// Rules: Model/ClipGain.swift (ClipGainSlider).

struct ClipGainSliderView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let track: Track
    let region: Region
    let clipHeight: CGFloat
    /// The window it sits in: its own selection decides which clips move with it.
    var window: ToolWindow = .tracks
    /// Keep the parent's conditional layer alive while a real drag owns its press.
    var onDragActive: (Bool) -> Void = { _ in }
    /// A scroll passing over never takes the slider (UI/ToolCursor.swift).
    @State private var gate = PressGate()
    /// The drag under way: every clip it moves and each one's gain when it began.
    @State private var origins: [UUID: (track: UUID, decibels: Double)]? = nil
    @GestureState private var dragLive = false
    @State private var dragSerial = 0

    /// The arrangement's modifier must be down for any new adjustment. A drag
    /// that already began is allowed to finish at its original pointer release.
    private var canBeginAdjustment: Bool { window != .tracks || session.cmdHeld }

    private var height: CGFloat { CGFloat(ClipGainSlider.height(clipHeight: Double(clipHeight))) }
    private var trackLength: CGFloat { CGFloat(ClipGainSlider.trackLength(height: Double(height))) }

    var body: some View {
        let db = region.gainDecibels
        let pos = CGFloat(ClipGainSlider.position(db))
        let unity = CGFloat(ClipGainSlider.position(0))
        let lit = origins != nil
        VStack(spacing: 0) {
            Text(ClipGain.shortText(db))
                .font(.system(size: 10, weight: .semibold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(lit ? paletteWatch.accent : Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(height: CGFloat(ClipGainSlider.readoutHeight))
            // The track: its slot, the level filled up to the thumb, a tick at 0 dB, the thumb.
            ZStack(alignment: .bottom) {
                Capsule().fill(Hardware.textSecondary.opacity(0.35)).frame(width: 3)
                Capsule().fill(paletteWatch.accent).frame(width: 3, height: max(3, trackLength * pos))
                Rectangle().fill(Hardware.textSecondary).frame(width: 12, height: 1)
                    .offset(y: -trackLength * unity)
                RoundedRectangle(cornerRadius: 2.5)
                    .fill(lit ? paletteWatch.accent : Hardware.textPrimary)
                    .overlay(Rectangle().fill(Hardware.popover.opacity(0.8)).frame(height: 1))
                    .frame(width: 20, height: 9)
                    .offset(y: -(trackLength * pos - 4.5))
            }
            .frame(width: CGFloat(ClipGainSlider.width), height: trackLength)
            .padding(.bottom, CGFloat(ClipGainSlider.padding))
        }
        .padding(.top, CGFloat(ClipGainSlider.padding))
        .frame(width: CGFloat(ClipGainSlider.width), height: height)
        .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.popover))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(lit ? paletteWatch.accent : ColorPalette.current.divider, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 7))
        .cursorZone(.fader)
        .highPriorityGesture(drag)
        .simultaneousGesture(TapGesture(count: 2).onEnded { resetGain() })
        .optionClickReset { resetGain() }
        .onChange(of: dragLive) { live in
            guard !live, origins != nil else { return }
            // SwiftUI may clear GestureState just before onEnded. Let that normal
            // commit run first; a cancelled gesture still discards its live edit.
            let serial = dragSerial
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard serial == dragSerial, !dragLive else { return }
                cancelDrag()
            }
        }
        .onChange(of: session.touchScrollActive) { active in if active { cancelDrag() } }
        .onChange(of: session.touchPinchActive) { active in if active { cancelDrag() } }
        .onDisappear { cancelDrag() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Clip gain")
        .accessibilityValue(ClipGain.text(db))
        .accessibilityAdjustableAction { dir in
            guard canBeginAdjustment else { return }
            let o = gainOrigins()
            session.setClipGain(o, delta: dir == .increment ? 1 : -1, anchor: region.id, commit: true)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .local)
            .updating($dragLive) { _, live, _ in live = true }
            .onChanged { g in
                guard gate.admit(g.startLocation) else { return }
                guard !session.touchScrollActive, !session.touchPinchActive, !PressDown.multiTouched else {
                    cancelDrag(); return
                }
                if origins == nil {
                    guard canBeginAdjustment else { return }
                    let o = gainOrigins()
                    guard !o.isEmpty else { return }
                    dragSerial &+= 1
                    origins = o
                    onDragActive(true)
                }
                step(g, commit: false)
            }
            .onEnded { g in
                let pressed = gate.end(g.startLocation)
                guard origins != nil else { return }
                guard pressed, !session.touchScrollActive, !session.touchPinchActive,
                      !PressDown.multiTouched else { cancelDrag(); return }
                step(g, commit: true)
                origins = nil
                onDragActive(false)
            }
    }

    private func resetGain() {
        guard canBeginAdjustment, origins == nil else { return }
        session.changeClipGain(regionID: region.id, trackID: track.id, by: nil)
    }

    private func cancelDrag() {
        guard origins != nil else { return }
        origins = nil
        session.cancelLiveEdit()
        onDragActive(false)
    }

    /// This clip and, when it is among them, every clip selected in its window.
    private func gainOrigins() -> [UUID: (track: UUID, decibels: Double)] {
        window == .audioEditor ? session.audioEditorGainOrigins(regionID: region.id, trackID: track.id)
                               : session.clipGainOrigins(regionID: region.id, trackID: track.id)
    }

    private func step(_ g: DragGesture.Value, commit: Bool) {
        guard let o = origins else { return }
        let d = ClipGainSlider.delta(dy: Double(g.translation.height), length: Double(trackLength), fine: session.shiftHeld)
        session.setClipGain(o, delta: d, anchor: region.id, commit: commit)
    }
}

// MARK: - The mouse wheel sets clip gain
//
// With the Clip Gain tool picked, a mouse wheel turned over an audio clip (Tracks area) or a
// region (audio editor) raises (up) or lowers (down) its gain as heavily as a drag: 20 pt of
// wheel travel a dB (Shift 80 pt; ClipGain.wheelDelta) instead of scrolling; every selected clip moves with it when it is among
// them. One undo step per wheel turn. A trackpad swipe or Magic Mouse scroll still scrolls.
// The clip under the pointer comes from hover (RegionView, the audio editor lane); the scroll
// handlers (UI/TracksGestures.swift, Editors/TwoFingerGestures.swift) ask `take` first.

enum ClipGainWheel {
    /// The audio clip under the pointer, and the window it is in. Main thread only.
    private(set) static var hovered: (region: UUID, track: UUID, window: ToolWindow)? = nil
    private static var origins: [UUID: (track: UUID, decibels: Double)] = [:]
    private static var anchor: UUID? = nil
    private static var total = 0.0
    private static var lastY: CGFloat = 0

    static func hover(region: UUID, track: UUID, window: ToolWindow) { hovered = (region, track, window) }
    static func leave(region: UUID) { if hovered?.region == region { hovered = nil } }
    static func leave(window: ToolWindow) { if hovered?.window == window { hovered = nil } }

    /// A scroll in `window`: true when it is a wheel turn this rule takes (the caller doesn't scroll).
    static func take(_ g: UIPanGestureRecognizer, window: ToolWindow, session: Session) -> Bool {
        guard Trackpad.isWheel(g), let v = g.view else { return false }
        let y = g.translation(in: v).y
        if g.state == .began {
            finish(session)
            guard session.activeTool(window) == .gain, let h = hovered, h.window == window else { return false }
            let o = window == .tracks ? session.clipGainOrigins(regionID: h.region, trackID: h.track)
                                      : session.audioEditorGainOrigins(regionID: h.region, trackID: h.track)
            guard !o.isEmpty else { return false }
            origins = o; anchor = h.region; total = 0; lastY = 0
        }
        guard let anchor else { return false }
        let fine = session.shiftHeld || g.modifierFlags.contains(.shift)
        let step = ClipGain.wheelDelta(dy: Double(y - lastY), fine: fine)
        lastY = y
        if step != 0 {
            total += step
            session.setClipGain(origins, delta: total, anchor: anchor, commit: false)
        }
        if g.state != .began && g.state != .changed { finish(session) }
        return true
    }

    /// The turn is over: what it set is one undo step.
    private static func finish(_ session: Session) {
        guard let a = anchor else { return }
        if total != 0 { session.setClipGain(origins, delta: total, anchor: a, commit: true) }
        anchor = nil; origins = [:]; total = 0; lastY = 0
    }
}
