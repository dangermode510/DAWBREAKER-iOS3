// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

// MARK: - Hold a mixer strip's clip, drag it onto another strip: a copy lands there
//
// Both mixers (Classic and Alternate) show each track's clip in a tile (ClipTile,
// UI/ConsoleStrip.swift). Touch and hold the tile for a moment, then drag: the tile lifts, and
// the tile under the finger lights green when the clip can go on that track (same kind: audio on
// audio, MIDI on MIDI) or red with AUDIO ONLY / MIDI ONLY when it can't. Letting go on a green
// tile copies the clip onto that track at the same place in the song (Model/MixerClipCopy.swift,
// one undo step); the original stays. Near the mixer's left / right edge the strips scroll by
// themselves. Nothing floats over the mixer: the tiles themselves change.
//
// While a hold is on, the mixer's scroll lets go of the finger (TrackReorderHold, the same guard
// a strip's name plate uses), else the scroll would take the drag.

/// The clip drag in progress. Tiles register their UIKit host view so the tile under the finger
/// is found on demand (no frame reports while the mixer scrolls). Main thread only.
final class MixerClipDrag: ObservableObject {
    static let shared = MixerClipDrag()

    /// The track whose clip is held, and the track whose tile is under the finger. Not
    /// published: each tile watches its own ClipTileWatch (`watch(track:kind:)`), so a clip drag
    /// redraws only the held tile and the tile under the finger, never every strip.
    private(set) var sourceTrack: UUID? = nil { didSet { if sourceTrack != oldValue { relook() } } }
    private(set) var targetTrack: UUID? = nil { didSet { if targetTrack != oldValue { relook() } } }
    private(set) var sourceRegion: UUID? = nil
    private(set) var sourceKind: TrackKind = .audio
    /// A tap that ends a hold must not also open the clip's editor.
    private(set) var tapBlockedUntil: Date = .distantPast
    var tapBlocked: Bool { sourceTrack != nil || Date() < tapBlockedUntil }

    private struct Tile { weak var view: UIView?; let track: UUID }
    private var tiles: [ObjectIdentifier: Tile] = [:]
    private var finger: CGPoint = .zero
    private weak var session: Session?
    private let edge = MixerEdgeScroll()

    private var watches: [UUID: ClipTileWatch] = [:]

    /// One track's tile look (one object per track, kept for reuse).
    func watch(track: UUID, kind: TrackKind) -> ClipTileWatch {
        let w = watches[track] ?? ClipTileWatch()
        w.kind = kind
        watches[track] = w
        return w
    }

    /// Sets each tile's look; a tile whose look is unchanged is not touched (never redraws).
    private func relook() {
        for (track, w) in watches {
            let look = MixerClipTileState.of(track: track, kind: w.kind, source: sourceTrack,
                                             sourceKind: sourceKind, target: targetTrack)
            if look != w.state { w.state = look }
        }
    }

    func register(_ v: UIView, track: UUID) { tiles[ObjectIdentifier(v)] = Tile(view: v, track: track) }
    func unregister(_ v: UIView) { tiles[ObjectIdentifier(v)] = nil }

    /// The hold landed on `track`'s tile showing `region`.
    func begin(track: UUID, region: UUID, kind: TrackKind, session: Session) {
        self.session = session
        sourceRegion = region; sourceKind = kind
        sourceTrack = track
        targetTrack = nil
        tapBlockedUntil = .distantFuture
        edge.start(session: session) { [weak self] in self?.retarget() }
    }

    /// The finger moved (window points).
    func move(to p: CGPoint) {
        finger = p
        edge.finger = p
        retarget()
    }

    /// Ends the drag; returns (region, from, to) when it was let go on another track's tile.
    func end() -> (region: UUID, from: UUID, to: UUID)? {
        defer { cancel() }
        guard let s = sourceTrack, let r = sourceRegion, let t = targetTrack, t != s else { return nil }
        return (r, s, t)
    }

    func cancel() {
        edge.stop()
        sourceRegion = nil
        if sourceTrack != nil { sourceTrack = nil }
        if targetTrack != nil { targetTrack = nil }
        tapBlockedUntil = Date().addingTimeInterval(0.4)
    }

    private func retarget() {
        let t = tile(at: finger)
        let new = t == sourceTrack ? nil : t
        if new != targetTrack { targetTrack = new; if new != nil { UISelectionFeedbackGenerator().selectionChanged() } }
    }

    /// The track whose tile is under `p` (window points), only where the mixer shows it.
    private func tile(at p: CGPoint) -> UUID? {
        let visible = session?.trackReorder.horizontalHost?.frame()
        for (key, tile) in tiles {
            guard let v = tile.view, v.window != nil else { tiles[key] = nil; continue }
            let f = v.convert(v.bounds, to: nil)
            guard f.contains(p) else { continue }
            if let visible, visible.width > 0, !visible.contains(p) { continue }
            return tile.track
        }
        return nil
    }
}

/// How a clip tile looks during a clip drag. Pure; checked by the self-test.
/// One clip tile's look during a clip drag (MixerClipTileState). Main thread only.
final class ClipTileWatch: ObservableObject {
    @Published fileprivate(set) var state = MixerClipTileState.idle
    fileprivate var kind: TrackKind = .audio
}

enum MixerClipTileState: Equatable {
    case idle, lifted, accepts, refuses(String)

    static func of(track: UUID?, kind: TrackKind?, source: UUID?, sourceKind: TrackKind, target: UUID?) -> MixerClipTileState {
        guard let track, let source else { return .idle }
        if track == source { return .lifted }
        guard track == target, let kind else { return .idle }
        return MixerClipDrop.accepts(source: sourceKind, target: kind) ? .accepts : .refuses(MixerClipDrop.refusal(source: sourceKind))
    }
}

/// Tells the drag where this tile is on screen. Fills the tile, draws nothing, takes no touches.
private struct MixerClipTileProbe: UIViewRepresentable {
    let track: UUID
    func makeUIView(context: Context) -> UIView {
        let v = UIView(); v.isUserInteractionEnabled = false; v.backgroundColor = .clear
        MixerClipDrag.shared.register(v, track: track)
        return v
    }
    func updateUIView(_ v: UIView, context: Context) { MixerClipDrag.shared.register(v, track: track) }
    static func dismantleUIView(_ v: UIView, coordinator: ()) { MixerClipDrag.shared.unregister(v) }
}

/// The hold-then-drag on a clip tile.
private struct MixerClipDragHandle: ViewModifier {
    let track: UUID
    let kind: TrackKind
    /// The tile's clip (nil: nothing to drag).
    let region: UUID?
    @SessionRef private var session: Session
    @State private var held = false
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        content
            .background(MixerClipTileProbe(track: track).allowsHitTesting(false))
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.3, maximumDistance: 10)
                    .sequenced(before: DragGesture(minimumDistance: 4, coordinateSpace: .global))
                    .updating($pressing) { _, state, _ in state = true }
                    .onChanged { value in
                        guard case .second(true, let drag) = value else { return }
                        if !held {
                            // A tile with no clip has nothing to drag.
                            guard let r = region else { return }
                            held = true
                            TrackReorderHold.begin()          // the mixer's scroll lets go of the finger
                            MixerClipDrag.shared.begin(track: track, region: r, kind: kind, session: session)
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        }
                        if let drag { MixerClipDrag.shared.move(to: drag.location) }
                    }
                    .onEnded { _ in finish(commit: true) })
            // A touch taken away (a sheet, a second finger's scroll) never sends its end.
            .onChange(of: pressing) { on in if !on, held { finish(commit: false) } }
            .onDisappear { if held { finish(commit: false) } }
    }

    private func finish(commit: Bool) {
        guard held else { return }
        held = false
        TrackReorderHold.end()
        let drop = MixerClipDrag.shared.end()
        if commit, let d = drop, session.copyClip(d.region, fromTrack: d.from, toTrack: d.to) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }
}

extension View {
    /// Hold this clip tile, then drag it onto another strip's tile to copy the clip there.
    func mixerClipDrag(track: UUID, kind: TrackKind, region: UUID?) -> some View {
        modifier(MixerClipDragHandle(track: track, kind: kind, region: region))
    }
}
