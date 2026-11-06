// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Editors pane (E): the piano roll for MIDI tracks, the audio editor
/// for audio tracks, the Step Sequencer for a sequencer stack's main and rows.
struct EditorPaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.structureVersion
        if let id = session.editorTrackID, let track = session.project.track(id),
           let mainID = session.project.sequencerMainID(for: id), !(session.sequencerShowsRoll && mainID != id) {
            // A sequencer stack's main or row: its Step Sequencer (Editors/StepSequencerView.swift).
            let _ = track
            SequencerStackView(mainID: mainID)
        } else if let id = session.editorTrackID, let track = session.project.track(id) {
            switch track.kind {
            case .midi:
                if let mainID = session.project.sequencerMainID(for: id) {
                    // A sequencer row opened in the piano roll: a bar above it goes back to the grid.
                    VStack(spacing: 0) {
                        SequencerRollBar(mainID: mainID, rowName: track.name)
                        PianoRollView(trackID: id)
                    }
                } else {
                    // The Piano Roll is the MIDI editor of every other MIDI track.
                    PianoRollView(trackID: id)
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

/// Above the piano roll of a sequencer stack's row: which stack it belongs to, and the way back
/// to the Step Sequencer. Its own bar (nothing is drawn over the roll).
struct SequencerRollBar: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let mainID: UUID
    let rowName: String
    @EnvironmentObject var session: Session

    var body: some View {
        HStack(spacing: 10) {
            Button { session.showSequencerGrid() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                    Image(systemName: "square.grid.4x3.fill").font(.system(size: 12, weight: .semibold))
                    Text("STEP SEQUENCER").font(.system(size: 11, weight: .semibold)).kerning(0.5)
                }
                .foregroundStyle(Hardware.accent)
                .padding(.horizontal, 10).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.control))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to the Step Sequencer")
            Text("\(session.project.track(mainID)?.name ?? "") › \(rowName)")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1) }
    }
}
