// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Where a view is on screen, read only when asked
//
// A plain UIView put behind some content. It tells its owner when it enters or leaves a window,
// and the owner asks it for its frame at the moment it needs one (a drop landing, a context menu
// opening). Nothing is measured while the content scrolls: a GeometryReader reporting a frame
// ran on every scroll step for every lane, header, mixer strip and menu area.
// Used by the Shift-drag drop targets (UI/CopyKey.swift) and the context-menu areas (UI/DAWMenu.swift).

struct PlaceProbe: UIViewRepresentable {
    /// Re-registers when it changes (a reused probe now standing for something else).
    let key: AnyHashable
    /// Called with the probe when it enters a window (or its key changes), nil when it leaves.
    let placed: (PlaceProbeView?) -> Void

    func makeUIView(context: Context) -> PlaceProbeView {
        let v = PlaceProbeView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.configure(key: key, placed: placed)
        return v
    }

    func updateUIView(_ v: PlaceProbeView, context: Context) { v.configure(key: key, placed: placed) }

    static func dismantleUIView(_ v: PlaceProbeView, coordinator: ()) { v.leave() }
}

final class PlaceProbeView: UIView {
    private var key: AnyHashable?
    private var placed: ((PlaceProbeView?) -> Void)?

    func configure(key: AnyHashable, placed: @escaping (PlaceProbeView?) -> Void) {
        let changed = key != self.key
        self.placed = placed
        guard changed else { return }
        if self.key != nil { leave() }
        self.key = key
        if window != nil { placed(self) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { placed?(self) } else { placed?(nil) }
    }

    func leave() { placed?(nil) }

    /// The frame in `space`'s coordinates (nil: the window's), or nil while it is off any window
    /// or hidden here or by a parent (a closed dock keeps its views but hides them).
    func shownFrame(in space: UIView?) -> CGRect? {
        guard window != nil, !isHiddenOnScreen else { return nil }
        if let space, space.window !== window { return nil }
        return convert(bounds, to: space)
    }

    private var isHiddenOnScreen: Bool {
        var v: UIView? = self
        while let x = v { if x.isHidden || x.alpha < 0.01 { return true }; v = x.superview }
        return false
    }
}
