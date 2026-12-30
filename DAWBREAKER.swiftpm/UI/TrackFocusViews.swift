// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Track focus on screen (Model/TrackFocus.swift)
//
//   FocusInk          the selection edge: full accent on the focused track, a dimmer accent on
//                     the other selected tracks (headers and mixer strips, both themes), and the
//                     accent wash that lights a selected track header from edge to edge.
//   TrackIconMenu     a header's track icon: the track menu, or Select Track when the Tracks
//                     area shows only one track.
//   TrackSearchKey    the magnifying glass above the track headers and its search panel.

enum FocusInk {
    static func edge(selected: Bool, focused: Bool, accent: Color) -> Color {
        focused ? accent : selected ? accent.opacity(0.45) : .clear
    }

    /// The highlight across a selected track header: an accent wash over the whole row, strongest
    /// on the focused track, so a selection reads at a glance and not only by the edge bar.
    static func wash(selected: Bool, focused: Bool, accent: Color) -> Color {
        focused ? accent.opacity(washFocused) : selected ? accent.opacity(washSelected) : .clear
    }

    /// The outline round a selected track header (same weights as the edge).
    static func outline(selected: Bool, focused: Bool, accent: Color) -> Color {
        focused ? accent.opacity(0.9) : selected ? accent.opacity(0.4) : .clear
    }

    static let washFocused = 0.28
    static let washSelected = 0.15
}

/// A track header's icon. A tap opens the track menu (on every selected track), or, when only
/// this one track fits in the Tracks area, the Select Track menu to pick which track it shows.
struct TrackIconMenu<IconLabel: View>: View {
    let track: Track
    @ViewBuilder let label: () -> IconLabel

    var body: some View {
        Menu { TrackIconMenuContent(track: track) } label: { label() }
            .accessibilityLabel("\(track.name) track icon")
            .accessibilityHint("Opens the track menu, or Select Track when only one track is shown")
    }
}

/// Decided when the menu opens: the one-track view lists the tracks, else the track menu.
private struct TrackIconMenuContent: View {
    let track: Track
    @EnvironmentObject var session: Session
    var body: some View {
        if session.showsSingleTrack { SelectTrackMenuItems() } else { TrackMenu(track: track) }
    }
}

/// Select Track: every track by number and name; the shown (focused) one is ticked.
struct SelectTrackMenuItems: View {
    @EnvironmentObject var session: Session
    var body: some View {
        Text("Select Track")
        ForEach(Array(session.project.tracks.enumerated()), id: \.element.id) { i, t in
            Button { session.pickTrack(t.id) } label: {
                MenuCheckedRowLabel(checked: session.isTrackFocused(t.id)) { Text("\(i + 1)   \(t.name)") }
            }
        }
    }
}

/// The magnifying glass above the track headers: find a track by name or number.
struct TrackSearchKey: View {
    @EnvironmentObject var session: Session
    var body: some View {
        Button { session.trackSearchOpen = true } label: {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Find track")
        .popover(isPresented: $session.trackSearchOpen, arrowEdge: .bottom) {
            TrackSearchPanel().sessionScene(session).shellPopoverScene()
        }
    }
}

/// Type a name or a number; tap a result (or Return for the first) to select it alone and
/// scroll it into view.
struct TrackSearchPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var query = ""
    @FocusState private var typing: Bool

    var body: some View {
        let results = session.trackSearchResults(query)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Hardware.textSecondary)
                TextField("Track name or number", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .focused($typing)
                    .onSubmit { if let first = results.first { session.pickTrack(first.id) } }
            }
            .padding(.horizontal, 10).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.control))
            if results.isEmpty {
                Text("No track matches").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(results) { t in row(t) }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .padding(14)
        .frame(width: 320)
        .background { if !paletteWatch.spatial { Hardware.popover } }
        .smokedPopover(paletteWatch)
        .onAppear { typing = true }
    }

    private func row(_ t: Track) -> some View {
        let focused = session.isTrackFocused(t.id)
        return Button { session.pickTrack(t.id) } label: {
            HStack(spacing: 10) {
                Text("\(session.trackNumber(t.id))").font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Hardware.textPrimary).frame(width: 34, height: 26)
                    .background(RoundedRectangle(cornerRadius: 4).fill(t.color.color.opacity(0.55)))
                Image(systemName: AltTrackIcon.name(t)).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary).frame(width: 20)
                Text(t.name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
                if focused { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Hardware.accent) }
            }
            .padding(.horizontal, 8).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(session.isTrackSelected(t.id) ? Hardware.accent.opacity(0.15) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(focused ? .isSelected : [])
    }
}
