// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - SHIFT in the display (Shift-drag to copy, Model/CopyDrag.swift)

/// SHIFT in the control bar's display: lit while Shift is held (the copy modifier for drags).
/// Only this word watches the copy key, so the rest of the bar doesn't redraw.
struct ShiftReadout: View {
    @ObservedObject var live: CopyKeyLive
    var lit: Color
    var size: CGFloat = 8
    var body: some View {
        Text("SHIFT").font(.system(size: size, weight: .bold, design: .monospaced)).kerning(1)
            .foregroundStyle(live.shift ? lit : lit.opacity(0.12))
            .lineLimit(1).fixedSize()
            .accessibilityLabel("Shift")
            .accessibilityValue(live.shift ? "Down" : "Up")
    }
}

// MARK: - Where tracks sit on screen, for a plug-in or channel strip dropped on one

/// A drop sees only the real editing viewport, not the drawing under a dock.
private final class TrackDropViewportBox {
    weak var probe: PlaceProbeView?
}
private struct TrackDropViewportKey: EnvironmentKey {
    static let defaultValue: TrackDropViewportBox? = nil
}
private extension EnvironmentValues {
    var trackDropViewportBox: TrackDropViewportBox? {
        get { self[TrackDropViewportKey.self] }
        set { self[TrackDropViewportKey.self] = newValue }
    }
}
private struct TrackDropViewport: ViewModifier {
    @State private var box = TrackDropViewportBox()
    @State private var key = UUID()
    func body(content: Content) -> some View {
        content.environment(\.trackDropViewportBox, box)
            .background(PlaceProbe(key: key) { [box] in box.probe = $0 }.allowsHitTesting(false))
    }
}

private struct TrackDropTargetFrame: ViewModifier {
    @Environment(\.trackDropViewportBox) private var viewport
    let trackID: UUID?
    let targets: TrackDropTargets
    @State private var key = UUID()

    func body(content: Content) -> some View {
        // Asked for its window frame only when a drop lands (UI/PlaceProbe.swift).
        content.background(PlaceProbe(key: "\(key)|\(trackID?.uuidString ?? "shield")") { [key, trackID, viewport, weak targets] probe in
            guard let targets else { return }
            guard let probe else { targets.remove(key); return }
            let reader: () -> CGRect? = { [weak probe, viewport] in
                guard let frame = probe?.shownFrame(in: nil) else { return nil }
                guard let viewport else { return frame }
                guard let visible = viewport.probe?.shownFrame(in: nil) else { return nil }
                let clipped = frame.intersection(visible)
                return clipped.isNull || clipped.isEmpty ? nil : clipped
            }
            if let trackID { targets.set(key, track: trackID, reader: reader) } else { targets.setShield(key, reader: reader) }
        }.allowsHitTesting(false))
    }
}

extension View {
    func trackDropViewport() -> some View { modifier(TrackDropViewport()) }

    /// A Shift-dragged plug-in or channel strip let go over this view lands on `trackID`.
    func trackDropTarget(_ trackID: UUID, in targets: TrackDropTargets) -> some View {
        modifier(TrackDropTargetFrame(trackID: trackID, targets: targets))
    }

    /// A window drawn over the tracks (the Efx Rack): a drop on it is on no track.
    func trackDropShield(in targets: TrackDropTargets) -> some View {
        modifier(TrackDropTargetFrame(trackID: nil, targets: targets))
    }
}
