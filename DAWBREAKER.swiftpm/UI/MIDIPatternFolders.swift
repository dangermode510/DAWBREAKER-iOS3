// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Library › MIDI Files › Factory Patterns
//
// The factory MIDI patterns (Model/MIDIPatternLibrary.swift), one folder per genre (A to Z) that
// opens in place (UI/LibraryAccordion.swift, remembered). A genre with one kind of pattern (every
// genre of the current pack: chord loops) lists its rows straight inside; a genre with several
// opens into one folder each for the chord progressions, melodies, basslines and full loops. Each row has its chords under the name,
// its key, tempo and length under those, and a Play key on the right that loops the pattern on the
// selected MIDI track's instrument (Model/LibraryMIDIPreview.swift). A row drags onto the Tracks
// area like any MIDI file: Import Tempo / Match Project Tempo (Model/Session+MIDIFileDrop.swift).
// Two-finger tap: Add to Favorites.

struct MIDIPatternFolders: View {
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        ForEach(MIDIPatternLibrary.genres, id: \.self) { genre in
            let groups = MIDIPatternLibrary.patterns(genre: genre)
            LibraryAccordion(key: LibraryFolderKey.midiPatterns(genre)) { open in
                LibraryFolderLabel(title: genre, icon: "folder", count: groups.reduce(0) { $0 + $1.patterns.count }, open: open)
            } content: {
                // One part: its rows sit in the genre folder (made only while it is open).
                // Several: each part is its own folder, its rows made only while that is open.
                if groups.count == 1, let only = groups.first {
                    ForEach(only.patterns) { MIDIPatternRow(pattern: $0, depth: 1) }
                } else {
                    ForEach(groups) { group in
                        LibraryAccordion(key: LibraryFolderKey.midiPatterns(genre + "/" + group.part)) { open in
                            LibraryFolderLabel(title: group.title, icon: "folder", count: group.patterns.count, open: open, depth: 1)
                        } content: {
                            ForEach(group.patterns) { MIDIPatternRow(pattern: $0, depth: 2) }
                        }
                    }
                }
            }
        }
    }
}

struct MIDIPatternRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let pattern: MIDIPattern
    var depth = 1

    var body: some View {
        // Keep the original name; show compact key, ordered degrees and tempo only.
        MIDIFileRowLayout(icon: pattern.icon, title: pattern.title, lines: [pattern.browserMetadata],
                          details: "", url: MIDIPatternLibrary.url(pattern), depth: depth, wrapMetadata: true)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(pattern.title), \(pattern.genre) \(pattern.part.lowercased()), \(pattern.key), degrees \(pattern.degreeLine), \(pattern.bpm) BPM.")
            .accessibilityHint("Drag onto the Tracks area to add it: Import Tempo or Match Project Tempo.")
            .dawContextMenu {
                FavoriteMenuButton(id: pattern.favoriteID)
            }
            .onDrag {
                guard let url = MIDIPatternLibrary.url(pattern) else { return NSItemProvider() }
                return DragPayload(kind: .midiFile, fileURL: url).itemProvider
            }
    }
}

/// A MIDI file row in the Library (factory patterns, your own files): its icon, the name, any
/// lines under it (the chords, up to two lines each), the details line (key · tempo · length,
/// shrinking a little before it would be cut), and the Play key on the right. The text column
/// takes the width left beside the key, so a long line wraps or shortens instead of running
/// past the row's edge. The row grows with its text.
struct MIDIFileRowLayout: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let icon: String
    let title: String
    var lines: [String] = []
    let details: String
    let url: URL?
    var depth = 0
    var wrapMetadata = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Hardware.capBlue).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                // A long file name wraps once, then shortens in the middle (names differ at the end).
                Text(title).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary)
                    .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                ForEach(lines.filter { !$0.isEmpty }, id: \.self) { line in
                    Text(line).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(wrapMetadata ? nil : 2).fixedSize(horizontal: false, vertical: true)
                }
                if !details.isEmpty {
                    Text(details).font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if let url { LibraryMIDIPlayKey(url: url) }
        }
        .padding(.leading, LibraryIndent.of(depth))
        .libraryRow(minHeight: 48, vertical: 7)
    }
}

/// Play / Stop for one MIDI file in the Library (Model/LibraryMIDIPreview.swift): the file loops
/// on the selected MIDI track's instrument at the project tempo. Lit (Stop) while it plays;
/// dimmed while no MIDI track is selected (a press then says to pick one). Watches only the
/// preview, never the session, so a selection change redraws the keys and nothing else.
struct LibraryMIDIPlayKey: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @SessionRef private var session: Session
    @ObservedObject private var preview = LibraryMIDIPreview.shared
    let url: URL

    var body: some View {
        let on = preview.playing == url
        let ready = on || preview.hasTarget
        Button { preview.toggle(url, session: session) } label: {
            Image(systemName: on ? "stop.fill" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(on ? paletteWatch.accentInk : (ready ? Hardware.capBlue : Hardware.textSecondary))
                .frame(width: 30, height: 30)
                .neuKey(on: on, fill: paletteWatch.control, onFill: paletteWatch.accent, corner: 15, depth: 2)
                .opacity(ready ? 1 : 0.55)
                .frame(width: 44, height: 44)          // the touch target; the key is drawn 30 pt
                .contentShape(Rectangle())
        }
        .shellKeyPress()
        .accessibilityLabel(on ? "Stop" : "Play")
        .accessibilityHint(ready ? "Plays this MIDI file on the selected track's instrument, looping, at the project tempo."
                                 : "Select a MIDI track first: the file plays on its instrument.")
    }
}
