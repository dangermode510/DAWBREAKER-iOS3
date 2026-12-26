// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - "Create new track with…" after sounds land on the track headers
//
// A popover at the drop point (Model/HeaderDrop.swift), 2026-11-06:
//   Q-Sampler     a new track, Q-Sampler in its instrument slot, mapped from C3 (one sound)
//   Sequencer Stack   a new sequencer stack, one Q-Sampler track per sound, the Step Sequencer
//   Add to SEQ n      on a sequencer stack's main, or several sounds on a row: more rows (one
//                     sound on a row never asks: it replaces the row's sound, Model/HeaderDrop.swift)
//   Replace Sound     one sound on a Q-Sampler track (not a sequencer lane): its sample
//                     swapped, mapped from C3, clips and settings kept
//   Cancel            nothing happens
// It is the one intentional pop-up of a header drop (listed in docs/STATUS.md); tapping
// outside it is Cancel.

struct SampleDropChoiceView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let choice: SampleDropChoice
    @ObservedObject var session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Text("Create new track with…")
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
            choices
        }
        .padding(16)
        .frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 14).fill(paletteWatch.popover.opacity(paletteWatch.spatial ? SpatialLook.contextMenuOpacity(paletteWatch) : 1)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(paletteWatch.textPrimary.opacity(paletteWatch.strongEdges ? 0.48 : 0.14), lineWidth: 1))
    }

    private var choices: some View {
        VStack(spacing: 8) {
            let many = choice.payload.sounds.count > 1
            let stack = choice.trackID.flatMap { session.project.sequencerMainID(for: $0) }.flatMap { session.project.track($0) }
            let sampler = many ? nil : session.quickSamplerTrack(choice.trackID)
            if !many {
                row("Q-Sampler", detail: "New track · the sound mapped from \(NoteName.of(NoteName.sampleRoot))", icon: "pianokeys", accent: stack == nil && sampler == nil) {
                    let payload = choice.payload
                    session.sampleDropChoice = nil
                    session.sampleToKeyboard(payload)
                }
            }
            row("Sequencer Stack", detail: many ? "Each sound on its own track · Step Sequencer" : "The sound on its own track · Step Sequencer",
                icon: "square.grid.4x3.fill", accent: many && stack == nil) {
                let payload = choice.payload
                session.sampleDropChoice = nil
                session.createSequencerStack(payload)
            }
            if let stack {
                row("Add to \(stack.name)", detail: many ? "A new row and track for each sound" : "A new row and track in this stack",
                    icon: "plus.square.on.square", accent: true) {
                    let payload = choice.payload
                    session.sampleDropChoice = nil
                    session.addSequencerRows(payload, to: stack.id)
                }
            }
            if let sampler {
                row("Replace Sound on \(sampler.name)", detail: "Its Q-Sampler plays this sound · clips stay", icon: "arrow.triangle.2.circlepath", accent: true) {
                    let payload = choice.payload
                    session.sampleDropChoice = nil
                    session.replaceQuickSamplerSound(payload, trackID: sampler.id)
                }
            }
            row("Cancel", detail: nil, icon: "xmark", accent: false) {
                session.sampleDropChoice = nil
            }
        }
    }

    private func row(_ title: String, detail: String?, icon: String, accent: Bool, action: @escaping () -> Void) -> some View {
        DropChoiceRow(title: title, detail: detail, icon: icon, accent: accent, action: action)
    }
}

/// One choice of a drop pop-up (this one and the MIDI file tempo choice, UI/MIDIFileDropChoiceView.swift):
/// icon key (lit = the suggested choice), title, one-line detail.
struct DropChoiceRow: View {
    let title: String
    let detail: String?
    let icon: String
    let accent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent ? Hardware.accentInk : Hardware.textPrimary)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 7).fill(accent ? Hardware.accent : Hardware.control))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 9).fill(Hardware.panelLight.opacity(0.28)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
