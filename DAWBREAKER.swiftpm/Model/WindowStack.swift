// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - The pop-up windows' stacking order (UI/FloatingWindowStack.swift)
//
// The Step Sequencer, Efx Rack, Strum & Expression, Quick Quantize, Strip Silence, Bounce In Place, Modulation and plug-in windows float over
// the workspace. The window last pressed (any press: a tap, a drag on its title bar or a knob,
// a click) or last opened draws on top of every other one; the rest keep their order behind it.
// Plug-in windows share one place in the stack and keep their own back-to-front order inside it
// (Session.openPluginWindows). Pure (no UIKit) so tools/windowisolation/check.sh runs it on Linux.

/// One kind of pop-up window. Every plug-in window is `.plugins`.
enum FloatingWindowKind: String, CaseIterable, Sendable {
    case sequencer, rack, expression, quantize, stripSilence, plugins
    case bounceInPlace
    case modulation, playSurface
}

/// One window on screen: a single window of a kind, or one plug-in's window.
enum FloatingWindowID: Hashable, Sendable {
    case window(FloatingWindowKind)
    case plugin(UUID)

    var kind: FloatingWindowKind {
        switch self {
        case .window(let k): return k
        case .plugin: return .plugins
        }
    }
}

struct WindowStack: Equatable, Sendable {
    /// Back to front. Before anything is pressed: the order the layers always had (the
    /// sequencer under the rack, so a lane's Audio FX… shows over it; plug-ins on top).
    private(set) var order: [FloatingWindowKind] = [.sequencer, .rack, .expression, .quantize, .stripSilence, .bounceInPlace, .modulation, .playSurface, .plugins]

    /// `kind` goes on top. False when it already was (nothing to redraw).
    @discardableResult
    mutating func raise(_ kind: FloatingWindowKind) -> Bool {
        guard order.last != kind else { return false }
        order.removeAll { $0 == kind }
        order.append(kind)
        return true
    }

    /// The drawing order of a kind's layer: higher draws over lower.
    func z(_ kind: FloatingWindowKind) -> Double { Double(order.firstIndex(of: kind) ?? 0) }

    /// The front-most of the kinds showing (nil = none showing).
    func front(among shown: Set<FloatingWindowKind>) -> FloatingWindowKind? {
        order.last { shown.contains($0) }
    }

    /// How far past a window's edge its resize handles still take a press (and bring it forward).
    static let edgeReach: CGFloat = 6

    /// The window a press at `p` lands on: of every window whose frame (grown by `edgeReach`)
    /// holds it, the one drawn on top (plug-in windows by `pluginOrder`, back to front).
    /// nil = no window there.
    func touched(_ p: CGPoint, frames: [FloatingWindowID: CGRect], pluginOrder: [UUID]) -> FloatingWindowID? {
        func rank(_ id: FloatingWindowID) -> (Double, Int) {
            switch id {
            case .window(let k): return (z(k), 0)
            case .plugin(let u): return (z(.plugins), pluginOrder.firstIndex(of: u) ?? -1)
            }
        }
        let reach = Self.edgeReach
        return frames.filter { entry in
            // A face no longer in the visible plug-in order may still have a sampled frame
            // while tucking or changing track. It must not receive presses or steal focus.
            if case .plugin(let id) = entry.key, !pluginOrder.contains(id) { return false }
            return entry.value.insetBy(dx: -reach, dy: -reach).contains(p)
        }.keys.max { rank($0) < rank($1) }
    }
}
