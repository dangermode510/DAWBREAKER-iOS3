// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: GLOW's face; the sound is checked by GlowAudioSelfTest (Tests/GlowAudioSelfTest.swift).

@MainActor extension SelfTest {
    static func glowRegressions(_ check: (Bool, String) -> Void) {
        GlowAudioSelfTest.run(check)
        // The face: MODE is a swinging lever, not a lit-key hotspot.
        let face = ApprovedFaces.layout(for: "danger.glow")
        let lever = face?.toggles.first(where: { $0.id == "glow.mode" })
        check(lever != nil && lever!.angles.count == 2 && lever!.angles[0] != lever!.angles[1],
              "R GLOW: MODE must be a toggle with a different lever angle for COMP and LIMIT")
        check(face?.buttons.contains(where: { $0.id == "glow.mode" }) == false, "R GLOW: MODE must not also be a lit-key button")
    }
}
