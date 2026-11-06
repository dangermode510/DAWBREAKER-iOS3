// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Editors pane (E): the piano roll for MIDI tracks, the audio editor
/// for audio tracks.
struct EditorPaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.structureVersion
        if let id = session.editorTrackID, let track = session.project.track(id) {
            switch track.kind {
            case .midi:
                // The Piano Roll is the MIDI editor (the Step Sequencer and BreakBoss were removed
                // on Nov 6 to start a sequencer from scratch).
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
