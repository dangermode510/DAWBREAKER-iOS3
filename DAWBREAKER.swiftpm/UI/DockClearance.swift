// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - B and V: floating windows move out of the docked windows' way (2026-11-13, 2026-11-18)
//
// When Quick Track comes on screen (B, or Shift-V bringing it back with the pop-ups), every
// floating window that reaches below its top bar glides up just enough to sit above it. When the
// Fader window opens (V), or widens for its aux strips, every floating window that reaches left
// of its right edge glides right just enough to sit past it. With both open, windows clear both
// (`WindowFrames.cleared(_:rightOf:above:in:minimum:)`). Windows already clear stay put.
// It is a one-time nudge, not a fixed place: the windows stay floating, are dragged and resized
// anywhere afterwards, and stay where they are when Quick Track or the Fader window closes.

extension Session {
    /// Moves every floating window (plug-in windows, the floating Efx Rack, the Step Sequencer,
    /// Strum & Expression, Quick Quantize, LOCKSMITH) that overlaps the Fader window or Quick
    /// Track out of their way, in a workspace of `size`.
    func clearDockedWindows(in size: CGSize) {
        let left = faderDockRight(total: size.width)
        let top = quickTrackTop(column: size.height)
        guard left != nil || top != nil else { return }
        // One rule for every kind of window: its frame as drawn, its minimum size, its setter.
        func clear(_ f: CGRect, minimum: CGSize, _ keep: (CGRect) -> Void) {
            if let c = WindowFrames.cleared(f, rightOf: left, above: top, in: size, minimum: minimum) { keep(c) }
        }
        Motion.run(.window) {
            let plugins = pluginWindowLayout(in: size).frames
            for id in shownPluginWindows {
                if let f = plugins[id] { clear(f, minimum: PluginWindowLayout.minimumSize) { setPluginWindowFrame(id, $0) } }
            }
            if let id = floatingRackID {
                typealias G = FloatingRackGeometry
                clear(G.clamp(rackWindowFrame(id) ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { setRackWindowFrame(id, $0) }
            }
            if let id = floatingSequencerID {
                typealias G = BeatWindowGeometry
                clear(G.clamp(sequencerWindowFrame(id) ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { setSequencerWindowFrame(id, $0) }
            }
            if expressionOpen {
                typealias G = ExpressionWindowGeometry
                clear(G.clamp(expressionWindowFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { expressionWindowFrame = $0 }
            }
            if quickQuantizeOpen {
                typealias G = QuickQuantizeGeometry
                clear(G.clamp(quickQuantizeFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { quickQuantizeFrame = $0 }
            }
            if stripSilenceOpen {
                typealias G = StripSilenceGeometry
                clear(G.clamp(stripSilenceFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { stripSilenceFrame = $0 }
            }
            if chordGeneratorOpen {
                typealias G = ChordGeneratorGeometry
                clear(G.clamp(chordGeneratorFrame ?? G.defaultFrame(in: size), in: size), minimum: G.minimumSize) { chordGeneratorFrame = $0 }
            }
        }
    }
}

extension View {
    /// The workspace (`size`): floating windows make room each time Quick Track comes on screen,
    /// the Fader window opens, or the Fader window widens for its aux strips.
    func clearsDockedWindows(_ session: Session, size: CGSize) -> some View {
        onChange(of: session.quickTrackShowing) { showing in
            if showing { session.clearDockedWindows(in: size) }
        }
        .onChange(of: session.faderDockOpen) { open in
            if open { session.clearDockedWindows(in: size) }
        }
        .onChange(of: session.faderDockAuxIDs.count) { _ in
            if session.faderDockOpen { session.clearDockedWindows(in: size) }
        }
    }
}
