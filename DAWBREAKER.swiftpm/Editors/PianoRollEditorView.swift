// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Editors pane (E): the piano roll and the Step Sequencer for MIDI tracks, the audio editor
/// for audio tracks.
struct EditorPaneView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.structureVersion
        if let id = session.editorTrackID, let track = session.project.track(id) {
            switch track.kind {
            case .midi:
                // Every MIDI track has both editors (Logic's Piano Roll / Step Sequencer tabs). Both
                // show the same region's notes, so an edit in one is in the other at once.
                VStack(spacing: 0) {
                    editorSwitch(id, breakBoss: session.breakBoss(on: id) != nil)
                    if session.stepSequencerTracks.contains(id) {
                        StepSequencerView(trackID: id, state: session.stepSeq)
                            .id(id)
                            // Library drops: onto this track, at the playhead (the step grid has no song beats).
                            .libraryDrop(trackID: id) { _ in session.playheadBeats }
                    } else {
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

    /// Both editors, like Logic's Piano Roll / Step Sequencer tabs; OPEN BREAKBOSS on a BreakBoss track.
    private func editorSwitch(_ id: UUID, breakBoss: Bool) -> some View {
        let step = session.stepSequencerTracks.contains(id)
        return HStack(spacing: 3) {
            if ShellTheme.isAlternate {
                AltSegmented(options: ["Piano Roll", "Step Sequencer"], selected: step ? "Step Sequencer" : "Piano Roll", segmentWidth: 130, height: 26) { o in
                    if o == "Piano Roll" { session.stepSequencerTracks.remove(id) } else { session.stepSequencerTracks.insert(id) }
                }
            } else {
                SquareSwitch(title: "PIANO ROLL", isOn: !step, onColor: Hardware.accent, width: 96) { session.stepSequencerTracks.remove(id) }
                SquareSwitch(title: "STEP SEQUENCER", isOn: step, onColor: Hardware.capGreen, width: 124) { session.stepSequencerTracks.insert(id) }
            }
            Spacer()
            if breakBoss {
                Button { if let inst = session.project.track(id)?.instrument { session.openPluginWindow(inst.instanceID) } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.forward.square").font(.system(size: 11, weight: .semibold))
                        Text("OPEN BREAKBOSS").font(.system(size: 10, weight: .bold, design: .monospaced)).kerning(1)
                    }
                    .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 10).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.panelLight))
                }
                .buttonStyle(.plain)
            }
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
