// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Key focus: the grey border and the touch that moves it (Model/KeyFocus.swift)
//
// The Tracks area, the Editors pane and the Mixer each say where they sit (`KeyFocusFrames`);
// one probe on the window sees every touch begin (it never takes the touch: it fails at once,
// so nothing under it changes) and gives the key focus to the window the touch landed in. Touches
// on a floating window (plug-in, rack, sequencer) leave the focus where it is. The focused window
// wears a thin grey border drawn inside its own edge, which takes no touches and moves nothing.

/// Where each key focus window sits on screen (main thread only).
enum KeyFocusFrames {
    static var frames: [KeyFocusArea: CGRect] = [:]
}

extension View {
    /// This view is a key focus window: it records its frame and wears the grey border when it
    /// has the focus (only while two or more such windows are open).
    func keyFocusArea(_ area: KeyFocusArea) -> some View { modifier(KeyFocusBorder(area: area)) }
}

private struct KeyFocusBorder: ViewModifier {
    let area: KeyFocusArea
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        let lit = session.showsKeyFocusBorder && session.keyFocus == area
        content
            .background(GeometryReader { g in
                let f = g.frame(in: .global)
                Color.clear
                    .onAppear { KeyFocusFrames.frames[area] = f }
                    .onChange(of: f) { KeyFocusFrames.frames[area] = $0 }
            })
            .onDisappear { KeyFocusFrames.frames[area] = nil }
            .overlay(Rectangle().strokeBorder(Color.gray.opacity(lit ? 0.85 : 0), lineWidth: 2)
                .motion(.window, value: lit)      // only the border fades
                .allowsHitTesting(false))
    }
}

/// Sees every touch begin on the window, brings a pressed pop-up window to the front and moves
/// the key focus; fails at once, so it never takes a touch from anything (installed by KeyHost).
final class KeyFocusTouchProbe: UIGestureRecognizer, UIGestureRecognizerDelegate {
    weak var session: Session?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        defer { state = .failed }
        guard let session, let window = view, let p = touches.first?.location(in: window) else { return }
        FloatingNavVisibility.shared.dismissTouchOutside(p)
        // A press on a pop-up window brings it to the front (Model/Session+WindowStack.swift).
        session.pressFloatingWindow(at: p)
        // A floating window over the docks keeps its touches to itself.
        guard GestureShields.covering(p).isEmpty,
              let area = KeyFocusArea.touched(p, frames: KeyFocusFrames.frames, open: session.keyFocusAreas) else { return }
        session.setKeyFocus(area)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
