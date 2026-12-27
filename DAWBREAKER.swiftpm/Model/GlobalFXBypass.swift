// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Global FX bypass (the FX key in the Tracks area's bar)
//
// Takes every Audio FX slot on every track, aux and the master out of the sound at once, to
// hear the mix dry; the instruments, MIDI FX, faders and sends stay. A tap latches it; holding
// the key bypasses only while it is held (momentary), so a quick before/after needs no second
// press. Nothing in the song changes: each slot's own bypass is kept, there is no undo step,
// and the song always opens with the effects in. The engine reads AudioEngine.globalFXBypass
// where it works out each slot's bypass (one graph pass, click-free like any bypass).

/// What the key does with a press: a tap toggles the latch; a hold is momentary.
enum GlobalFXBypassRule {
    /// Held this long or more, the press was momentary (seconds).
    static let holdSeconds: Double = 0.35

    /// The bypass while the key is down: the opposite of what it was before the press.
    static func whilePressed(latched: Bool) -> Bool { !latched }

    /// The latch after release: a tap flips it, a hold leaves it as it was.
    static func latchAfterRelease(latched: Bool, heldFor: Double) -> Bool {
        heldFor >= holdSeconds ? latched : !latched
    }
}

extension Session {
    /// The bypass the engine is using now (latched or held).
    var fxBypassed: Bool { engine.globalFXBypass }

    /// The FX key went down: the bypass flips straight away, so a hold is heard at once.
    func fxBypassPressed() {
        fxBypassPressedAt = ProcessInfo.processInfo.systemUptime
        setGlobalFXBypass(GlobalFXBypassRule.whilePressed(latched: fxBypassLatched))
    }

    /// The FX key came up: a tap keeps the new state, a hold goes back to the latched one.
    func fxBypassReleased() {
        guard let down = fxBypassPressedAt else { return }
        fxBypassPressedAt = nil
        fxBypassLatched = GlobalFXBypassRule.latchAfterRelease(latched: fxBypassLatched,
                                                              heldFor: ProcessInfo.processInfo.systemUptime - down)
        setGlobalFXBypass(fxBypassLatched)
    }

    /// Keyboard and menus: latch on or off.
    func toggleGlobalFXBypass() {
        fxBypassLatched.toggle()
        setGlobalFXBypass(fxBypassLatched)
    }

    private func setGlobalFXBypass(_ on: Bool) {
        guard engine.globalFXBypass != on else { return }
        liveLAN?.endForUnsupportedRuntime("Global FX bypass")
        engine.globalFXBypass = on
        engine.apply(project)
        fxBypassVersion += 1
        flash(on ? "ALL AUDIO FX BYPASSED" : "AUDIO FX IN")
    }
}
