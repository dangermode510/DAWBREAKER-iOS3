// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Editors pane (E): the piano roll for MIDI tracks, the audio editor
/// for audio tracks. A step sequencer's lanes are MIDI tracks: their notes ARE the steps, so the
/// piano roll edits them directly. Only the sequencer's main points to its window
/// (UI/BeatSequencerWindow.swift).
struct EditorPaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        if let mainID = session.editorSequencerID {
            // A step sequencer's main: its grid is in the Step Sequencer window (E opens it). Its
            // lanes open in the piano roll below like any MIDI track.
            sequencerPointer(mainID)
        } else if let id = session.editorTrackID, let track = session.project.track(id) {
            switch track.kind {
            case .midi:
                // The Piano Roll is the MIDI editor of every other MIDI track.
                PianoRollView(trackID: id)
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

    /// The pane on a sequencer stack: where its steps are, and a key that opens the window.
    private func sequencerPointer(_ mainID: UUID) -> some View {
        let name = session.project.track(mainID)?.name ?? "SEQ"
        let showing = session.floatingSequencerID == mainID
        return VStack(spacing: 12) {
            Spacer()
            Text("STEP SEQUENCER").font(.system(size: 24, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.textPrimary)
            Text("\(name)'s steps are in the Step Sequencer window: press E with \(name) selected to open or close it. Pick one of its lanes (or ROLL on a lane) to edit those same steps here in the piano roll.")
                .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).multilineTextAlignment(.center).frame(maxWidth: 480)
            Button { if showing { session.closeSequencerWindow() } else { session.openSequencerWindow(mainID) } } label: {
                Text(showing ? "CLOSE STEP SEQUENCER" : "OPEN STEP SEQUENCER").font(.system(size: 12, weight: .bold)).kerning(0.5)
                    .foregroundStyle(Hardware.textPrimary)
                    .padding(.horizontal, 16).frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Hardware.control))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Hardware.workspace)
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text(title).font(.system(size: 24, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.textPrimary)
            Text(text).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).multilineTextAlignment(.center).frame(maxWidth: 480)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Hardware.workspace)
    }
}

