// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Editors pane (E): the piano roll, DAWBREAKER's Step Sequencer and BreakBoss's own
/// sequencer (its Face 2) for MIDI tracks, the audio editor for audio tracks.
struct EditorPaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.structureVersion
        if let id = session.editorTrackID, let track = session.project.track(id) {
            switch track.kind {
            case .midi:
                // Every MIDI track has three editors (Tyrone, Nov 5: both sequencers work): the Piano
                // Roll, DAWBREAKER's Step Sequencer (any instrument; its steps are the region's notes, so
                // it and the piano roll edit the same clip) and BreakBoss's own sequencer (Face 2, its
                // kits and patterns; picking it on a track without BreakBoss loads BreakBoss there, one undo).
                VStack(spacing: 0) {
                    editorSwitch(id)
                    switch session.editorPage(for: id) {
                    case .breakBoss:
                        if let bb = session.breakBoss(on: id) {
                            SequencerView(controller: bb.controller, loop: bb.controller.screenPattern)
                                .id(id)
                                // Library drops: onto this track, at the playhead (Face 2 has no song beats).
                                // A sound dropped on a track header in the rack swaps that track's sound.
                                .libraryDrop(trackID: id) { _ in session.playheadBeats }
                        }
                    case .stepSequencer:
                        StepSequencerView(trackID: id, state: session.stepSeq)
                            .id(id)
                            // Library drops: onto this track, at the playhead (the step grid has no song beats).
                            // A sound dropped on a row header swaps that row's BreakBoss pad.
                            .libraryDrop(trackID: id) { _ in session.playheadBeats }
                    case .pianoRoll:
                        PianoRollView(trackID: id)
                    }
                }
            case .audio:
                // Library drops: onto this track at the beat under the finger.
                let model = session.audioEditor
                AudioEditorView(trackID: id, model: model)
                    .libraryDrop(trackID: id) { p in model.scrollBeats + Double(p.x - AudioEditorView.scaleWidth) / model.pointsPerBeat }
            case .bus, .master:
                placeholder("EDITOR", "Buses and the master have no editor. Select a track and press E.")
                    .libraryDrop(trackID: nil) { _ in session.playheadBeats }
            }
        } else {
            // No track: a dropped instrument or sound makes a new track.
            placeholder("EDITOR", "Select a track and press E.")
                .libraryDrop(trackID: nil) { _ in session.playheadBeats }
        }
    }

    /// The three editors, like Logic's Piano Roll / Step Sequencer tabs, plus BreakBoss's own.
    private func editorSwitch(_ id: UUID) -> some View {
        let page = session.editorPage(for: id)
        return HStack(spacing: 3) {
            if ShellTheme.isAlternate {
                AltSegmented(options: Session.MidiEditorPage.allCases.map(\.rawValue), selected: page.rawValue, segmentWidth: 124, height: 26) { o in
                    if let p = Session.MidiEditorPage(rawValue: o) { session.showEditorPage(p, trackID: id) }
                }
            } else {
                SquareSwitch(title: "PIANO ROLL", isOn: page == .pianoRoll, onColor: Hardware.accent, width: 96) { session.showEditorPage(.pianoRoll, trackID: id) }
                SquareSwitch(title: "STEP SEQUENCER", isOn: page == .stepSequencer, onColor: Hardware.capGreen, width: 124) { session.showEditorPage(.stepSequencer, trackID: id) }
                SquareSwitch(title: "BREAKBOSS", isOn: page == .breakBoss, onColor: Hardware.capAmber, width: 96) { session.showEditorPage(.breakBoss, trackID: id) }
            }
            Spacer()
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text(title).font(.system(size: 24, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.textPrimary)
            Text(text).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).multilineTextAlignment(.center).frame(maxWidth: 480)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Hardware.surround)
    }
}
