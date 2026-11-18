// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - MS26 pointer: what a trackpad / mouse press does where the pointer rests
//
// MS26's own rule, with no dependency outside this app: the faceplate's knobs, switches, jacks
// and the patch cords, in the order the panel stacks them (PatchHardwarePanel's ZStack: knobs,
// switches, cords, the router's cord-tap area, jacks on top). The panel's touch targets are sized
// by the same numbers (`knobGrip`, `switchSlot`, `switchGrip`, `jackGrip`), so the shape and
// the press always agree. The host turns a shape into the pointer through `\.ms26PointerSink`
// (MSPointer.swift); without a host nothing is shown. Pure, checked by tools/stockpointer/check.sh.

enum MS26PointerShape: String, CaseIterable {
    /// A pot: drag to turn.
    case knob
    /// A switch lever: drag or tap to flip.
    case toggle
    /// A jack: drag to patch a cord (or lift one end of a plugged cord), tap for the router menu.
    case jack
    /// A cord on the router: tap to open it in the router menu.
    case cord
}

enum MS26PointerRule {
    struct Knob { var x, y, radius: Double }
    struct Switch { var id: String; var x, y: Double }
    struct Jack { var x, y: Double }

    /// The touch circle round a knob (half the side of its square frame).
    static func knobGrip(radius r: Double) -> Double { max(58, r * 2.15) / 2 }
    /// The touch circle round a jack: the 34 pt socket plus 7 pt every way.
    static let jackGrip: Double = 17 + 7
    /// How near a cord a tap on the router picks it.
    static let cordReach: Double = 16

    /// A switch's slot, standing up (a lying switch swaps the sides).
    static func switchSlot(id: String) -> CGSize {
        switch id {
        case "oscAPWMSrc", "oscBPWMSrc": return CGSize(width: 21, height: 58)
        case "lfoShape": return CGSize(width: 25, height: 56)
        default: return CGSize(width: 23, height: 41)
        }
    }
    static func switchLies(id: String) -> Bool { id == "lfoSync" }
    /// The switch's touch frame: its slot plus 12 pt each side and 8 pt above and below.
    static func switchGrip(id: String) -> CGSize {
        let s = switchSlot(id: id)
        let f = switchLies(id: id) ? CGSize(width: s.height, height: s.width) : s
        return CGSize(width: f.width + 24, height: f.height + 16)
    }

    /// The shape at `p` (panel points). `cordNear` answers whether a cord lies within `cordReach`
    /// (asked only inside the router area); `routerOnly`: the expanded router (no knobs or switches).
    static func shape(at p: CGPoint, knobs: [Knob], switches: [Switch], jacks: [Jack], routerArea: CGRect,
                      routerOnly: Bool, cordNear: (CGPoint) -> Bool) -> MS26PointerShape? {
        let x = Double(p.x), y = Double(p.y)
        for j in jacks where (x - j.x) * (x - j.x) + (y - j.y) * (y - j.y) <= jackGrip * jackGrip { return .jack }
        if routerArea.contains(p) { return cordNear(p) ? .cord : nil }
        guard !routerOnly else { return nil }
        for s in switches {
            let g = switchGrip(id: s.id)
            if abs(x - s.x) <= Double(g.width) / 2 && abs(y - s.y) <= Double(g.height) / 2 { return .toggle }
        }
        for k in knobs {
            let r = knobGrip(radius: k.radius)
            if (x - k.x) * (x - k.x) + (y - k.y) * (y - k.y) <= r * r { return .knob }
        }
        return nil
    }
}
