// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - B opens Quick Track: floating windows move up out of its way (2026-11-13)
//
// When Quick Track comes on screen (B, or Shift-V bringing it back with the pop-ups), every
// floating window that reaches below its top bar glides up just enough to sit above it
// (`WindowFrames.cleared`), so Quick Track is in full view. Windows already clear stay put.
// It is a one-time nudge, not a fixed place: the windows stay floating, are dragged and resized
// anywhere afterwards, and stay where they are when Quick Track closes.

extension Session {
    /// Moves every floating window (plug-in windows, the floating Efx Rack, the Step Sequencer,
    /// Strum & Expression) that overlaps Quick Track up above it, in a workspace of `size`.
    func clearQuickTrack(in size: CGSize) {
        guard let top = quickTrackTop(column: size.height) else { return }
        // One rule for every kind of window: its frame as drawn, its minimum height, its setter.
        func clear(_ f: CGRect, minimumHeight: CGFloat, _ keep: (CGRect) -> Void) {
            if let c = WindowFrames.cleared(f, above: top, minimumHeight: minimumHeight) { keep(c) }
        }
        Motion.run(.window) {
            let plugins = pluginWindowLayout(in: size).frames
            for id in shownPluginWindows {
                if let f = plugins[id] { clear(f, minimumHeight: PluginWindowLayout.minimumSize.height) { setPluginWindowFrame(id, $0) } }
            }
            if let id = floatingRackID {
                typealias G = FloatingRackGeometry
                clear(G.clamp(rackWindowFrame(id) ?? G.defaultFrame(in: size), in: size), minimumHeight: G.minimumSize.height) { setRackWindowFrame(id, $0) }
            }
            if let id = floatingSequencerID {
                typealias G = BeatWindowGeometry
                clear(G.clamp(sequencerWindowFrame(id) ?? G.defaultFrame(in: size), in: size), minimumHeight: G.minimumSize.height) { setSequencerWindowFrame(id, $0) }
            }
            if expressionOpen {
                typealias G = ExpressionWindowGeometry
                clear(G.clamp(expressionWindowFrame ?? G.defaultFrame(in: size), in: size), minimumHeight: G.minimumSize.height) { expressionWindowFrame = $0 }
            }
            if quickQuantizeOpen {
                typealias G = QuickQuantizeGeometry
                clear(G.clamp(quickQuantizeFrame ?? G.defaultFrame(in: size), in: size), minimumHeight: G.minimumSize.height) { quickQuantizeFrame = $0 }
            }
            if chordGeneratorOpen {
                typealias G = ChordGeneratorGeometry
                clear(G.clamp(chordGeneratorFrame ?? G.defaultFrame(in: size), in: size), minimumHeight: G.minimumSize.height) { chordGeneratorFrame = $0 }
            }
        }
    }
}

extension View {
    /// The workspace (`size`): floating windows make room each time Quick Track comes on screen.
    func clearsQuickTrack(_ session: Session, size: CGSize) -> some View {
        onChange(of: session.quickTrackShowing) { showing in
            if showing { session.clearQuickTrack(in: size) }
        }
    }
}
