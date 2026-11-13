// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The Ghost key's menu (Model/GhostNotes.swift)
//
// Two-finger tap or right-click the Ghost key in the piano roll header for this menu (every shell
// theme): ghost notes on / off, Show All / Show None, then a Tracks drop-down with one checkbox
// per MIDI track and a swatch in the colour its ghosts draw in. Every row stays open when tapped,
// so several tracks can be ticked or unticked in one go; Done at the bottom closes the menu (tap
// outside and Esc still do too). More than six tracks scroll inside the drop-down so Done stays
// in reach (GhostPicker). A tap on the key still turns ghost notes on and off.

struct GhostTracksMenu: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// The track being edited: its other regions show as ghosts too, marked "This Track".
    let editingTrackID: UUID?
    @EnvironmentObject var session: Session
    /// The Tracks drop-down: open when the menu opens, its header folds it away.
    @State private var tracksOpen = true

    /// Redrawn on every pick (`Session.changeGhosts` touches `gesture`): `project` is not published.
    var body: some View { Watching(session.gesture) { menu } }

    @ViewBuilder private var menu: some View {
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
                dropDownHeader(count: tracks.count)
                if tracksOpen { trackList(tracks) }
            }
        }
        .dawMenuStaysOpen()
        Divider()
        DAWMenuDoneRow()
    }

    /// The drop-down's header: "Tracks", how many are ticked, and a chevron that folds the list.
    private func dropDownHeader(count: Int) -> some View {
        let summary = GhostPicker.summary(shown: session.project.ghostShownCount, of: count)
        return Button { tracksOpen.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: tracksOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 20)
                Text("Tracks").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 8)
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(Hardware.textSecondary)
                    .lineLimit(1)
            }
        }
        .accessibilityLabel("Tracks")
        .accessibilityValue(summary)
        .accessibilityHint(tracksOpen ? "Folds the track list" : "Opens the track list")
    }

    /// One checkbox per track; a long list scrolls in its own box (two-finger scroll works there).
    @ViewBuilder private func trackList(_ tracks: [Track]) -> some View {
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(tracks) { t in row(t) }
        }
        .toggleStyle(DAWMenuCheckboxToggleStyle())
        if let height = GhostPicker.scrollHeight(tracks: tracks.count) {
            // Rows reach 14 pt past the list's inset (the panel's row edge); the box is widened by
            // the same so their pressed fill is not cut off.
            ScrollView(.vertical) { rows.padding(.horizontal, 14) }
                .scrollIndicators(.visible)
                .frame(height: CGFloat(height))
                .padding(.horizontal, -14)
        } else {
            rows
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
