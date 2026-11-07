// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Editors pane (E): the piano roll for MIDI tracks, the audio editor
/// for audio tracks. A sequencer stack's steps are in the Step Sequencer window
/// (UI/FloatingSequencerWindow.swift), not here.
struct EditorPaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        let _ = session.structureVersion
        if let id = session.editorTrackID, session.project.track(id) != nil, let mainID = session.project.sequencerMainID(for: id) {
            // A sequencer stack's main or lane: its steps are edited in the Step Sequencer window
            // (E opens it). A lane's notes come from its steps, so there is no piano roll for it;
            // the clips a lane exports to the Drum Buss open in the piano roll.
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
            Text("\(name)'s steps are edited in the Step Sequencer window. Press E with the stack, one of its lanes or one of its clips selected to open or close it.")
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
        .background(Hardware.surround)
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

