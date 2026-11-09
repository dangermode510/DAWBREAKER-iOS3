// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: track stacks as folders in the mixer (Model/MixerFolders.swift)
//
// R MIXER FOLDERS: which strips a mixer shows (a closed folder hides everything inside it,
// nested folders included), the folders each strip is drawn in (outermost first, a main in its
// own), where each folder's band starts and ends (separate folders side by side never run
// together), the rail depth every strip shares, and its height.
// Pure enough to run on Linux: tools/mixerfolders/check.sh.

enum MixerFolderSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // A1 · SUM 1 [ B1 · SUB 2 [ C1 · C2 ] · B2 ] · SEQ 1 [ L1 · L2 ] · A2
        let a1 = UUID(), sum = UUID(), b1 = UUID(), sub = UUID(), c1 = UUID(), c2 = UUID(), b2 = UUID()
        let seq = UUID(), l1 = UUID(), l2 = UUID(), a2 = UUID()
        func rows(sumClosed: Bool = false, subClosed: Bool = false, seqClosed: Bool = false) -> [MixerFolderRow] {
            [MixerFolderRow(id: a1, parent: nil, isMain: false, collapsed: false),
             MixerFolderRow(id: sum, parent: nil, isMain: true, collapsed: sumClosed),
             MixerFolderRow(id: b1, parent: sum, isMain: false, collapsed: false),
             MixerFolderRow(id: sub, parent: sum, isMain: true, collapsed: subClosed),
             MixerFolderRow(id: c1, parent: sub, isMain: false, collapsed: false),
             MixerFolderRow(id: c2, parent: sub, isMain: false, collapsed: false),
             MixerFolderRow(id: b2, parent: sum, isMain: false, collapsed: false),
             MixerFolderRow(id: seq, parent: nil, isMain: true, collapsed: seqClosed),
             MixerFolderRow(id: l1, parent: seq, isMain: false, collapsed: false),
             MixerFolderRow(id: l2, parent: seq, isMain: false, collapsed: false),
             MixerFolderRow(id: a2, parent: nil, isMain: false, collapsed: false)]
        }

        // Shown strips.
        let open = rows()
        check(MixerFolders.shown(open) == [a1, sum, b1, sub, c1, c2, b2, seq, l1, l2, a2], "R MIXER FOLDERS: every strip shows while every folder is open, in track order")
        check(MixerFolders.shown(rows(subClosed: true)) == [a1, sum, b1, sub, b2, seq, l1, l2, a2], "R MIXER FOLDERS: a closed folder hides its subtracks, its main stays")
        check(MixerFolders.shown(rows(sumClosed: true)) == [a1, sum, seq, l1, l2, a2], "R MIXER FOLDERS: a closed folder hides the folders inside it too")
        check(MixerFolders.shown(rows(sumClosed: true, seqClosed: true)) == [a1, sum, seq, a2], "R MIXER FOLDERS: every folder closed leaves the mains and loose tracks")

        // Chains.
        check(MixerFolders.chain(of: a1, in: open).isEmpty, "R MIXER FOLDERS: a loose track sits in no folder")
        check(MixerFolders.chain(of: sum, in: open) == [sum], "R MIXER FOLDERS: a main is drawn in its own folder")
        check(MixerFolders.chain(of: c1, in: open) == [sum, sub], "R MIXER FOLDERS: a track in a nested folder lists them outermost first")
        check(MixerFolders.chain(of: sub, in: open) == [sum, sub], "R MIXER FOLDERS: a nested main lists the folder it sits in, then its own")

        // Bands.
        let bands = MixerFolders.bands(open)
        check(bands[a1] == [] && bands[a2] == [], "R MIXER FOLDERS: loose strips have no band")
        check(bands[sum] == [MixerFolderBand(main: sum, starts: true, ends: false)], "R MIXER FOLDERS: a folder's band starts at its main")
        check(bands[b2] == [MixerFolderBand(main: sum, starts: false, ends: true)], "R MIXER FOLDERS: a folder's band ends at its last strip")
        check(bands[c2] == [MixerFolderBand(main: sum, starts: false, ends: false), MixerFolderBand(main: sub, starts: false, ends: true)],
              "R MIXER FOLDERS: a nested folder's band runs under the outer one and ends at its own last strip")
        check(bands[sub]?.last == MixerFolderBand(main: sub, starts: true, ends: false), "R MIXER FOLDERS: a nested folder's band starts at its main")
        check(bands[seq] == [MixerFolderBand(main: seq, starts: true, ends: false)] && bands[l2] == [MixerFolderBand(main: seq, starts: false, ends: true)],
              "R MIXER FOLDERS: the next folder starts its own band (never joined to the one before)")
        let closed = MixerFolders.bands(rows(subClosed: true, seqClosed: true))
        check(closed[sub] == [MixerFolderBand(main: sum, starts: false, ends: false), MixerFolderBand(main: sub, starts: true, ends: true)],
              "R MIXER FOLDERS: a closed folder's band is just its main, round at both ends")
        check(closed[seq] == [MixerFolderBand(main: seq, starts: true, ends: true)] && closed[l1] == nil, "R MIXER FOLDERS: hidden strips get no band")

        // One layout pass gives the same bands and depth.
        let oneLayout = MixerFolders.layout(open)
        check(oneLayout.bands == bands && oneLayout.depth == MixerFolders.depth(open), "R MIXER FOLDERS: the one-pass layout must match the bands and depth")

        // Depth and height.
        check(MixerFolders.depth(open) == 2, "R MIXER FOLDERS: the rail is as deep as the deepest strip on show")
        check(MixerFolders.depth(rows(subClosed: true)) == 2 && MixerFolders.depth(rows(sumClosed: true)) == 1,
              "R MIXER FOLDERS: a closed nested main still shows two levels; closing the outer one leaves one")
        check(MixerFolders.depth([MixerFolderRow(id: a1, parent: nil, isMain: false, collapsed: false)]) == 0 && MixerFolders.depth([]) == 0,
              "R MIXER FOLDERS: no folders, no rail")
        check(MixerFolders.railHeight(depth: 0, level: 6, gap: 3) == 0 && MixerFolders.railHeight(depth: 2, level: 6, gap: 3) == 18,
              "R MIXER FOLDERS: rail height = levels × (band + gap)")

        // A broken parent (a loop or a main that isn't there) never hangs or hides a strip.
        let x = UUID(), y = UUID()
        let loop = [MixerFolderRow(id: x, parent: y, isMain: true, collapsed: true), MixerFolderRow(id: y, parent: x, isMain: true, collapsed: true)]
        check(MixerFolders.shown(loop).count <= 2, "R MIXER FOLDERS: a parent loop must not hang")
        let orphan = [MixerFolderRow(id: x, parent: UUID(), isMain: false, collapsed: false)]
        check(MixerFolders.shown(orphan) == [x] && MixerFolders.chain(of: x, in: orphan).isEmpty, "R MIXER FOLDERS: a missing main hides nothing")
    }
}
