// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Library › MIDI Files › Factory Patterns
//
// The 1,706 factory MIDI patterns (Model/MIDIPatternLibrary.swift), one folder per genre that
// opens in place (UI/LibraryAccordion.swift, remembered), and inside it one folder each for the
// chord progressions, melodies, basslines and full loops. Each row has its chords under the name
// and its key, tempo and length on the right. A row drags onto the Tracks area like any MIDI file: Import Tempo /
// Match Project Tempo (Model/Session+MIDIFileDrop.swift). Two-finger tap: Add to Favorites.

struct MIDIPatternFolders: View {
    @PaletteWatch() private var paletteWatch: ColorPalette

    var body: some View {
        ForEach(MIDIPatternLibrary.genres, id: \.self) { genre in
            let groups = MIDIPatternLibrary.patterns(genre: genre)
            LibraryAccordion(key: LibraryFolderKey.midiPatterns(genre)) { open in
                LibraryFolderLabel(title: genre, icon: "folder", count: groups.reduce(0) { $0 + $1.patterns.count }, open: open)
            } content: {
                // Each part is its own folder (over 100 patterns a genre): rows are made only
                // while their folder is open.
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

struct MIDIPatternRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let pattern: MIDIPattern
    var depth = 1

    var body: some View {
        LibraryItemRow(icon: pattern.icon, tint: Hardware.capBlue, title: pattern.title,
                       subtitle: pattern.chordLine, depth: depth) {
            Text(pattern.details).font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                .lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(pattern.title), \(pattern.genre) \(pattern.part.lowercased()), \(pattern.key), \(pattern.bpm) BPM, \(pattern.bars) bars. Chords \(pattern.chords.joined(separator: ", ")).")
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
