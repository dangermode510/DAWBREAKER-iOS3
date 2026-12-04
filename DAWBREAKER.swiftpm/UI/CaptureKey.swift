// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Capture key (Flashback Capture, Shift-R), beside Record in every transport
//
// The Capture Recording key: a square frame with the record dot inside. Grey while there
// is nothing to capture; red as soon as a performance has been caught (`Session.flashbackLive`,
// checked 4 times a second). Pressing it drops the performance onto the track as a new region
// where it was played (Model/Session+Flashback.swift). Only this key watches the box. Its menu
// (two-finger tap, right-click, Ctrl-click) turns Step Recording on and off.

struct CaptureGlyph: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let ready: Bool
    var size: CGFloat = 18
    var body: some View {
        let ink = ready ? Analog.recordRed : paletteWatch.textSecondary.opacity(0.55)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).strokeBorder(ink, lineWidth: 2)
            Circle().fill(ink).frame(width: size * 0.44, height: size * 0.44)
        }
        .frame(width: size, height: size)
    }
}

/// Wraps a theme's key face around the glyph and owns the watching and the action.
struct CaptureKey<Face: View>: View {
    @EnvironmentObject var session: Session
    @ObservedObject var live: FlashbackLive
    let face: (Bool) -> Face

    init(live: FlashbackLive, @ViewBuilder face: @escaping (Bool) -> Face) {
        self.live = live
        self.face = face
    }

    var body: some View {
        Button { session.captureRecording() } label: { face(live.ready) }
            .buttonStyle(.plain)
            .onAppear { session.startFlashbackWatch() }
            // Two-finger tap, right-click or Ctrl-click: Step Recording (Model/Session+StepInput.swift).
            .dawContextMenu { StepRecordingMenuItems() }
            .accessibilityLabel(live.ready ? "Capture Recording, a performance is ready" : "Capture Recording, nothing to capture")
    }
}
