// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Series500 pack faces for the original dynamics
//
// Tyrone (2026-11-08): the pack's BUS COMPRESSOR is GLUE and WHITE 2A is GLOW (which should look
// like the classic opto leveller). SIBIL wore the pack's DE-ESSER until 2026-11-09, when Tyrone
// picked its DAWBREAKER face back (UI/ApprovedFaces.swift). These faces are the pack's assembled
// faceplates (Resources/FXFaces/fxface_p_*.jpg, 418 × 1254), measured by hand from the art; the
// knobs and lamps are the Series500 3D renders (Series500Registration), keys and levers are the
// printed ones. Only real parameters are wired.

extension ApprovedFaces {
    static let packFaces: [String: FaceLayout] = {
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 418, y: y / 1254) }
        func R(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect { CGRect(x: x0 / 418, y: y0 / 1254, width: (x1 - x0) / 418, height: (y1 - y0) / 1254) }
        func K(_ id: ParameterID, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, detents: [Double]? = nil) -> FaceKnob {
            FaceKnob(id: id, x: x / 418, y: y / 1254, r: r / 418, angle: 0, detents: detents)
        }
        func B(_ id: ParameterID, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> FaceButton {
            FaceButton(id: id, x: x / 418, y: y / 1254, w: w / 418, h: h / 1254)
        }
        let size = CGSize(width: 418, height: 1254)
        var m: [String: FaceLayout] = [:]

        // BUS COMPRESSOR → GLUE. MIX stays on the bay's dry/wet (no printed MIX on this face).
        var glueIn = B("glue.in", 300, 1015, 100, 86); glueIn.printedLit = true
        var glueBypass = B("glue.in", 148, 1145, 85, 43); glueBypass.invert = true; glueBypass.printedLit = true; glueBypass.tint = .bypassRed
        m["danger.glue"] = FaceLayout(image: "fxface_p_buscomp", size: size,
            knobs: [
                K("glue.threshold", 122, 496, 58), K("glue.makeup", 315, 496, 55),
                K("glue.attack", 117, 702, 40, detents: [0.1, 0.3, 1, 3, 10, 30]), K("glue.release", 315, 700, 38, detents: [0.1, 0.3, 0.6, 1.2, 3]),
                K("glue.ratio", 117, 872, 40, detents: [1.5, 2, 4, 10]), K("glue.schpf", 315, 872, 38)],
            buttons: [B("glue.auto", 120, 1015, 100, 86), glueIn, glueBypass],
            needles: [FaceNeedle(pivot: P(212, 330), low: P(320, 252), high: P(103, 254), source: .gainReductionVU, clip: R(55, 178, 370, 345))],
            lampSpecs: [FaceLampSpec(point: P(280, 1142), d: 0.0813, source: .param("glue.in"))])

        // WHITE 2A → GLOW. COMPRESS / LIMIT is GLOW's MODE (lever printed up, at COMPRESS).
        // METER GR / OUT is glow.meter: up = GR, the VU shows gain reduction (0 VU at none);
        // down = OUT (as printed), the VU shows output. MIX stays on the bay's dry/wet.
        var glowBypass = B("glow.in", 148, 1160, 127, 70); glowBypass.invert = true; glowBypass.printedLit = true; glowBypass.tint = .bypassRed
        m["danger.glow"] = FaceLayout(image: "fxface_p_white2a", size: size,
            knobs: [K("glow.gain", 207, 712, 84), K("glow.peak", 207, 1008, 85)],
            buttons: [glowBypass],
            toggles: [FaceToggle(id: "glow.mode", x: 103 / 418, y: 502 / 1254, r: 50 / 418, poses: [.printed, .flipped], axis: .vertical, printedToward: -1),
                      FaceToggle(id: "glow.meter", x: 302 / 418, y: 508 / 1254, r: 50 / 418, poses: [.flipped, .printed], axis: .vertical, printedToward: 1)],
            needles: [FaceNeedle(pivot: P(207, 363), low: P(104, 290), high: P(318, 293), source: .gainReductionOnVU(top: 3), clip: R(65, 205, 352, 375), showWhen: ("glow.meter", 0)),
                      FaceNeedle(pivot: P(207, 363), low: P(104, 290), high: P(318, 293), source: .vu(top: 3), clip: R(65, 205, 352, 375), showWhen: ("glow.meter", 1))],
            lampSpecs: [FaceLampSpec(point: P(292, 1160), d: 0.1053, source: .param("glow.in"))])
        return m
    }()
}
