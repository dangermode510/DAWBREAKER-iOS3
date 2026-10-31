// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// The Editors pane (E): the piano roll for MIDI tracks (with the Step Sequencer tab when
/// BreakBoss is the instrument), the audio editor for audio tracks.
struct EditorPaneView: View {
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.structureVersion
        if let id = session.selectedChannelID, let track = session.project.track(id) {
            switch track.kind {
            case .midi:
                if let bb = session.breakBoss(on: id) {
                    VStack(spacing: 0) {
                        editorSwitch(id)
                        if session.stepSequencerTracks.contains(id) {
                            SequencerView(controller: bb.controller, loop: bb.controller.screenPattern)
                                .id(id)
                        } else {
                            PianoRollView(trackID: id)
                        }
                    }
                } else {
                    PianoRollView(trackID: id)
                }
            case .audio:
                placeholder("AUDIO EDITOR", "The audio editor (waveform cuts, fades, stretch, pitch) arrives with recording in Milestone 4. Press E to go back.")
            case .bus, .master:
                placeholder("EDITOR", "Buses and the master have no editor. Select a track and press E.")
            }
        } else {
            placeholder("EDITOR", "Select a track and press E.")
        }
    }

    /// Drum tracks get both editors, like Logic's Piano Roll / Step Sequencer tabs.
    private func editorSwitch(_ id: UUID) -> some View {
        let step = session.stepSequencerTracks.contains(id)
        return HStack(spacing: 3) {
            SquareSwitch(title: "PIANO ROLL", isOn: !step, onColor: Hardware.capAmber, width: 96) { session.stepSequencerTracks.remove(id) }
            SquareSwitch(title: "STEP SEQUENCER", isOn: step, onColor: Hardware.capGreen, width: 124) { session.stepSequencerTracks.insert(id) }
            Spacer()
            Button { if let inst = session.project.track(id)?.instrument { session.openPluginWindow(inst.instanceID) } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.forward.square").font(.system(size: 11, weight: .semibold))
                    Text("OPEN BREAKBOSS").font(.system(size: 10, weight: .bold, design: .monospaced)).kerning(1)
                }
                .foregroundStyle(Hardware.cream).padding(.horizontal, 10).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.panelLight))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(Hardware.surround)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.seam).frame(height: 1) }
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Text(title).font(.system(size: 24, weight: .black, design: .monospaced)).kerning(3).foregroundStyle(Hardware.cream)
            Text(text).font(.system(size: 12)).foregroundStyle(Hardware.dim).multilineTextAlignment(.center).frame(maxWidth: 480)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Hardware.surround)
    }
}
