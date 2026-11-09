// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - A plug-in slot dragged from one mixer strip onto another (both themes)
//
// Touch and hold a slot, then drag. Inside its own box it slides up or down as before
// (PluginSlotGrip, UI/MixerPluginSlots.swift). Carried over the same kind of box on another strip
// (Audio FX over Audio FX, MIDI FX over MIDI FX), that box opens a gap where it will go and
// its edge lights green; a full box lights red. Letting go moves the plug-in there, with its
// settings; Shift or ⌥ held at release copies it instead (the original stays). Near the mixer's
// left / right edge the strips scroll by themselves. Nothing floats over the mixer: the boxes
// themselves change. Rules: PluginSlotDrop (Model/PluginSlotRules.swift); the edit:
// Session.dropPluginSlot (Model/Session+PluginSlotDrop.swift).

/// The drag in progress. Boxes register a touch-free UIKit probe, and the box under the finger is
/// found on demand (no frame reports while the mixer scrolls). Main thread only.
final class MixerSlotDrag: ObservableObject {
    static let shared = MixerSlotDrag()

    struct Source: Equatable {
        var track: UUID
        var section: PluginSlotDrop.Section
        var position: Int
    }

    /// The slot held, and the place on ANOTHER strip it would land (nil over its own strip,
    /// where the slot's own reorder shows the place, or over nothing).
    @Published private(set) var source: Source? = nil
    @Published private(set) var target: PluginSlotDrop.Spot? = nil
    @Published private(set) var verdict: PluginSlotDrop.Verdict = .accepts

    private struct Box {
        weak var view: PlaceProbeView?
        let track: UUID
        let section: PluginSlotDrop.Section
        /// The box's height and row sizes in content points (the Classic mixer is drawn scaled).
        let contentHeight: Double
        let metrics: PluginSlotMetrics
    }
    private var boxes: [ObjectIdentifier: Box] = [:]
    private var finger: CGPoint = .zero
    private weak var session: Session?
    private let edge = MixerEdgeScroll()

    /// A box's probe entered a window. A probe that left one reads no frame (PlaceProbeView.shownFrame)
    /// and its entry goes once the probe is gone.
    fileprivate func place(_ view: PlaceProbeView?, track: UUID, section: PluginSlotDrop.Section,
                           contentHeight: Double, metrics: PluginSlotMetrics) {
        guard let view else { return }
        boxes[ObjectIdentifier(view)] = Box(view: view, track: track, section: section, contentHeight: contentHeight, metrics: metrics)
    }

    /// True while the finger is over another strip's box (the held slot sits still at home).
    var overOtherStrip: Bool { target != nil }

    func begin(_ source: Source, session: Session) {
        self.session = session
        self.source = source
        target = nil
        verdict = .accepts
        edge.start(session: session) { [weak self] in self?.retarget() }
    }

    /// The finger moved (window points).
    func move(to p: CGPoint) {
        finger = p
        edge.finger = p
        retarget()
    }

    /// Ends the drag; the source and the place on another strip it was let go on (if any).
    func end() -> (source: Source, spot: PluginSlotDrop.Spot?)? {
        defer { cancel() }
        guard let s = source else { return nil }
        return (s, verdict == .accepts ? target : nil)
    }

    func cancel() {
        edge.stop()
        if source != nil { source = nil }
        if target != nil { target = nil }
    }

    /// The gap a box opens for the slot over it: how far its row `index` slides down.
    func offset(track: UUID, section: PluginSlotDrop.Section, index: Int, pitch: Double) -> Double {
        guard let t = target, t.track == track, t.section == section, verdict == .accepts, index >= t.position else { return 0 }
        return pitch
    }

    private func retarget() {
        guard let src = source else { return }
        var spot: PluginSlotDrop.Spot? = nil
        if let hit = boxUnder(finger), hit.box.section == src.section, hit.box.track != src.track,
           let t = session?.project.track(hit.box.track) {
            let loaded = hit.box.section == .audioFX ? t.rack.quickLoaded.count : t.midiRack.loadedCount
            spot = PluginSlotDrop.Spot(track: hit.box.track, section: hit.box.section,
                                       position: PluginSlotDrop.position(y: hit.y, metrics: hit.box.metrics, loaded: loaded))
            let v = t.slotDropVerdict(hit.box.section, sameTrack: false, copy: true)
            if v != verdict { verdict = v }
        }
        if spot != target {
            if spot?.track != target?.track, spot != nil { UISelectionFeedbackGenerator().selectionChanged() }
            target = spot
        }
    }

    /// The box under `p` (window points), only where the mixer shows it, and the finger's height
    /// in it in content points.
    private func boxUnder(_ p: CGPoint) -> (box: Box, y: Double)? {
        let visible = session?.trackReorder.horizontalHost?.frame()
        if let visible, visible.width > 0, !visible.contains(p) { return nil }
        for (key, box) in boxes {
            guard let v = box.view else { boxes[key] = nil; continue }
            guard let f = v.shownFrame(in: nil), f.contains(p), f.height > 0 else { continue }
            return (box, Double((p.y - f.minY) / f.height) * box.contentHeight)
        }
        return nil
    }
}

/// Edge auto-scroll of the mixer while something is dragged across it (a clip tile, a plug-in
/// slot), as when a strip is dragged (ReorderAutoScroll). `onScroll` runs after each step that
/// moved the strips, so the drag can find what is under the finger now.
final class MixerEdgeScroll {
    var finger: CGPoint = .zero
    private weak var session: Session?
    private var onScroll: () -> Void = {}
    private var link: CADisplayLink? = nil
    private var lastTick: CFTimeInterval = 0

    func start(session: Session, onScroll: @escaping () -> Void) {
        stop()
        self.session = session
        self.onScroll = onScroll
        let l = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l; lastTick = 0
    }

    func stop() {
        link?.invalidate(); link = nil
        onScroll = {}
    }

    fileprivate func tick(_ l: CADisplayLink) {
        let dt = lastTick == 0 ? 0 : min(0.05, l.timestamp - lastTick)
        lastTick = l.timestamp
        guard dt > 0, let host = session?.trackReorder.horizontalHost else { return }
        let f = host.frame()
        let v = ReorderAutoScroll.speed(finger: Double(finger.x), lo: Double(f.minX), hi: Double(f.maxX))
        guard v != 0, host.scrollBy(v * dt) != 0 else { return }
        onScroll()
    }

    private final class LinkTarget: NSObject {
        weak var owner: MixerEdgeScroll?
        init(_ owner: MixerEdgeScroll) { self.owner = owner }
        @objc func tick(_ l: CADisplayLink) { if let owner { owner.tick(l) } else { l.invalidate() } }
    }
}

extension View {
    /// This box takes plug-in slots dragged from other strips. Its frame is read only while a
    /// slot is dragged (UI/PlaceProbe.swift).
    func mixerSlotDropBox(track: UUID, section: PluginSlotDrop.Section, contentHeight: Double, metrics: PluginSlotMetrics) -> some View {
        background(PlaceProbe(key: "\(track)|\(section)|\(contentHeight)") { probe in
            MixerSlotDrag.shared.place(probe, track: track, section: section, contentHeight: contentHeight, metrics: metrics)
        }.allowsHitTesting(false))
    }
}
