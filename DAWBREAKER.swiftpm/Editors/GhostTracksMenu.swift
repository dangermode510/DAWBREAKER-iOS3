// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Ghost key's menu (Model/GhostNotes.swift)
//
// Hold the Ghost key in the piano roll header, or right-click it, for this menu (every shell
// theme): ghost notes on / off, Show All / Show None, then one switch per MIDI track with a
// swatch in the colour its ghosts draw in. A tap on the key still turns ghost notes on and off.

struct GhostTracksMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The track being edited: its other regions show as ghosts too, marked "This Track".
    let editingTrackID: UUID?
    @EnvironmentObject var session: Session

    var body: some View {
        let tracks = GhostNotes.tracks(in: session.project)
        Group {
            Toggle("Ghost Notes", isOn: $session.ghostNotesOn)
            Divider()
            Button { session.setAllGhostTracks(shown: true) } label: {
                Label("Show All Tracks", systemImage: "checklist.checked")
            }
            .disabled(tracks.isEmpty)
            Button { session.setAllGhostTracks(shown: false) } label: {
                Label("Show None", systemImage: "checklist.unchecked")
            }
            .disabled(tracks.isEmpty)
            Divider()
            if tracks.isEmpty {
                Text("No MIDI tracks")
            } else {
                Section("\(session.project.ghostShownCount) of \(tracks.count) tracks shown") {
                    ForEach(tracks) { t in row(t) }
                }
            }
        }
    }

    private func row(_ t: Track) -> some View {
        let shown = Binding(get: { session.project.ghostShown(t.id) },
                            set: { session.setGhostTrack(t.id, shown: $0) })
        return Toggle(isOn: shown) { GhostTrackRowLabel(track: t, isEditing: t.id == editingTrackID) }
            .accessibilityLabel("Ghost notes from \(t.name)")
    }
}

/// A track row: its ghost colour as a swatch, the name, and "This Track" on the edited one.
private struct GhostTrackRowLabel: View {
    let track: Track
    let isEditing: Bool

    var body: some View {
        let tint = track.color.color
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(tint.opacity(0.45))
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(tint, lineWidth: 1.2))
                .frame(width: 22, height: 12)
            Text(track.name).lineLimit(1)
            if isEditing {
                Text("This Track").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
            }
        }
    }
}
