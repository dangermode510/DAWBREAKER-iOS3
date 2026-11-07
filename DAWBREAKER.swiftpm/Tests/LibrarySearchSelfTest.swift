// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Library search (Model/LibrarySearchRank.swift, Model/LibrarySearch.swift), R LIBRARY SEARCH

enum LibrarySearchSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias R = LibrarySearchRank

        // Folding: case, accents and file-name separators don't matter.
        check(R.fold("808_Kick-Hard.WAV") == "808 kick hard wav", "R LIBRARY SEARCH: file names must fold to plain lower-case words")
        check(R.fold("Café  Rhodes") == "cafe rhodes", "R LIBRARY SEARCH: accents and double spaces must not matter")
        check(R.terms("   ").isEmpty, "R LIBRARY SEARCH: spaces alone are no search")
        check(R.terms("Kick 808") == ["kick", "808"], "R LIBRARY SEARCH: each typed word is its own term")

        // Every word must match, in any order, in the name or the keywords.
        let kick = R.fold("808 Kick Hard"), keys = R.fold("Drums / Trap kit")
        check(R.score(title: kick, keywords: keys, terms: R.terms("kick 808")) != nil, "R LIBRARY SEARCH: words must match in any order")
        check(R.score(title: kick, keywords: keys, terms: R.terms("kick trap")) != nil, "R LIBRARY SEARCH: a word may match the keywords (folder, maker, tags)")
        check(R.score(title: kick, keywords: keys, terms: R.terms("kick snare")) == nil, "R LIBRARY SEARCH: a word found nowhere must drop the item")

        // Ranking: the whole name, then names starting with it, then a word start, then inside.
        let t = R.terms("bass")
        let exact = R.score(title: "bass", keywords: "", terms: t) ?? 0
        let prefix = R.score(title: "bass drop", keywords: "", terms: t) ?? 0
        let word = R.score(title: "sub bass", keywords: "", terms: t) ?? 0
        let inside = R.score(title: "subbass", keywords: "", terms: t) ?? 0
        let keyword = R.score(title: "wobble", keywords: "bass", terms: t) ?? 0
        check(exact > prefix && prefix > word && word > inside && inside > keyword && keyword > 0,
              "R LIBRARY SEARCH: exact name > starts with > a word starts with > inside > keywords only")
        check(R.better((50, "Kick"), than: (50, "Kick Hard")) && R.better((60, "Zed"), than: (50, "Abc"))
              && R.better((50, "Abc"), than: (50, "Abd")),
              "R LIBRARY SEARCH: ties go to the shorter name, then A to Z")

        // The index groups matches, best first in each group, and finds every kind.
        let items = [
            LibraryItem(id: "a", group: .sounds, title: "Kick Long", subtitle: "", icon: "waveform", action: .kit("x")),
            LibraryItem(id: "b", group: .sounds, title: "Kick", subtitle: "", icon: "waveform", action: .kit("x")),
            LibraryItem(id: "c", group: .kits, title: "Boom Kit", subtitle: "", icon: "square", keywords: ["kick"], action: .kit("x")),
            LibraryItem(id: "d", group: .patterns, title: "Snare Roll", subtitle: "", icon: "square", action: .pattern("Snare Roll")),
        ]
        let groups = LibraryIndex.match([items], terms: R.terms("kick"))
        check(groups.map(\.group) == [.kits, .sounds] && groups.last?.items.map(\.id) == ["b", "a"],
              "R LIBRARY SEARCH: results must group by kind (in order) with the best match first")
        check(LibraryIndex.match([items], terms: []).isEmpty, "R LIBRARY SEARCH: an empty search shows no results")

        // What ships with the app is searchable: kits, patterns, kit sounds, presets, chains.
        let builtIn = LibraryIndex.builtInItems()
        let kinds = Set(builtIn.map(\.group))
        check(DrumKitLibrary.kits.isEmpty || (kinds.contains(.kits) && kinds.contains(.sounds)),
              "R LIBRARY SEARCH: drum kits and their sounds must be searchable")
        check(DrumKitLibrary.patterns.isEmpty || kinds.contains(.patterns), "R LIBRARY SEARCH: drum patterns must be searchable")
        check(builtIn.contains { if case .ms26Preset = $0.action { return true } else { return false } }
              && builtIn.contains { if case .chain = $0.action { return true } else { return false } },
              "R LIBRARY SEARCH: MS26 presets and Efx Rack chains must be searchable")
        check(Set(builtIn.map(\.id)).count == builtIn.count, "R LIBRARY SEARCH: every result needs its own id (lists draw by id)")
        // A kit drags as its sounds (a header drop makes a Sequencer Stack of them).
        if let kit = DrumKitLibrary.kits.first(where: { $0.sounds.count > 1 }) {
            let payload = builtIn.first { $0.id == "kit." + kit.id }?.dragPayload
            check(payload?.kind == .sample && (payload?.sounds.count ?? 0) > 1, "R LIBRARY SEARCH: a kit must drag as its sounds")
        }
    }
}
