// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - BreaKing pointer: what a trackpad / mouse press does where the pointer rests
//
// BreaKing's own rule, with no dependency outside this app: the face's 12 pads, the BPM window
// and its 14 knobs, in the order the face stacks them (BBFaceplateView.plate: knobs, then the
// transport, then the pads on top). Positions are the faceplate art's own pixels. The knobs'
// touch circle is sized by the same number (`knobGrip`), so the shape and the press always
// agree. The host turns a shape into the pointer through `\.bbPointerSink` (BBPointer.swift);
// without a host nothing is shown. Pure, checked by tools/stockpointer/check.sh.

enum BBPointerShape: String, CaseIterable {
    /// A pad: click to hit it (higher on the pad is softer), hold to open its sound.
    case pad
    /// A knob: drag up or right to turn it up.
    case knob
    /// The BPM window: drag up or down to change the tempo.
    case tempo
}

enum BBPointerRule {
    struct Knob { var x, y, r: Double }

    /// The touch circle round a knob: 1.6 × its cap radius (it reaches most of the way to the next knob).
    static func knobGrip(_ r: Double) -> Double { r * 1.6 }

    /// The shape at `p` (faceplate art pixels). `pads` and `bpmBox` are [left, top, right, bottom].
    static func shape(at p: CGPoint, pads: [[Double]], bpmBox: [Double], knobs: [Knob]) -> BBPointerShape? {
        let x = Double(p.x), y = Double(p.y)
        func inside(_ r: [Double]) -> Bool { r.count == 4 && x >= r[0] && x <= r[2] && y >= r[1] && y <= r[3] }
        for r in pads where inside(r) { return .pad }
        if inside(bpmBox) { return .tempo }
        for k in knobs {
            let g = knobGrip(k.r)
            if (x - k.x) * (x - k.x) + (y - k.y) * (y - k.y) <= g * g { return .knob }
        }
        return nil
    }
}
