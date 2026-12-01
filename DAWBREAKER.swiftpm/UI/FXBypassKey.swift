// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// Global FX bypass (Model/GlobalFXBypass.swift), just left of Mute All: lit while every Audio FX
/// is out. A tap latches it; held, it bypasses only until the finger lifts (momentary).
struct FXBypassKey: View {
    let height: CGFloat
    @EnvironmentObject var session: Session
    @State private var down = false
    @State private var gate = PressGate()

    var body: some View {
        let _ = session.fxBypassVersion
        let on = session.fxBypassed
        Text("FX").font(.system(size: 12, weight: .semibold))
            .foregroundStyle(on ? SwitchInk.on(Analog.recordRed) : Hardware.textPrimary)
            .frame(width: height + 6, height: height)
            .neuKey(on: on, fill: Hardware.control, onFill: Analog.recordRed, corner: 5, depth: 1.5)
            .scaleEffect(down ? 0.96 : 1)
            .animation(.easeOut(duration: 0.1), value: down)
            .contentShape(Rectangle().inset(by: -6))
            // Down and up of the key. A two-finger trackpad scroll over it presses nothing, so
            // the gate keeps it from flipping the bypass (PressGate, UI/ToolCursor.swift).
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard !down, gate.admit(g.startLocation) else { return }
                    down = true
                    session.fxBypassPressed()
                }
                .onEnded { g in
                    let real = gate.end(g.startLocation)
                    if down { down = false; session.fxBypassReleased() }
                    else if real { session.toggleGlobalFXBypass() }   // a tap the tracker saw only as it lifted
                })
            .accessibilityElement()
            .accessibilityLabel("Bypass all Audio FX")
            .accessibilityValue(on ? "Bypassed" : "In")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { session.toggleGlobalFXBypass() }
    }
}
