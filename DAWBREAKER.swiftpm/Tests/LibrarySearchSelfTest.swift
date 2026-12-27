// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Library search (Model/LibrarySearchRank.swift, Model/LibrarySearch.swift), R LIBRARY SEARCH

enum LibrarySearchSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias R = LibrarySearchRank

        // Folding: case, accents and file-name separators don't matter.
        check(R.fold("808_Kick-Hard.WAV") == "808 kick hard wav", "R LIBRARY SEARCH: file names must fold to plain lower-case words")
        check(R.fold("Café  Keys") == "cafe keys", "R LIBRARY SEARCH: accents and double spaces must not matter")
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

        // The same query must find every Library group, even when all browse sections are closed.
        let global = LibraryItem.Group.allCases.map { group in
            LibraryItem(id: "global.\(group.rawValue)", group: group, title: "Night Spark", subtitle: "",
                        icon: "star", action: .kit("x"))
        }
        let allGroups = LibraryIndex.match([Array(global.prefix(3)), Array(global.dropFirst(3)), global], terms: R.terms("night spark"))
        check(allGroups.map(\.group) == LibraryItem.Group.allCases
              && allGroups.allSatisfy { $0.items.count == 1 },
              "R LIBRARY SEARCH: every category is matched and duplicate IDs are removed")
        let url = URL(fileURLWithPath: "/tmp/Library/Kits/HH_01.wav")
        let sound = LibraryItem(id: "sound.hh", group: .sounds, title: "HH 01", subtitle: "Kit",
                                icon: "waveform", action: .sound(url, scope: nil))
        var tags = SoundUserTags()
        tags.tags = ["Late Night"]
        tags.genres = ["R&B"]
        var analysis = FileAnalysis()
        analysis.tempo = 127
        analysis.keyRoot = 9
        analysis.minor = true
        let context = SoundContext(analysis: [url.standardizedFileURL.path: analysis], tags: [sound.id: tags], songTempo: 120, songKey: (0, false))
        for q in ["hi hat", "late night", "r&b", "127 bpm", "a minor", "favorite wav", "audio file"] {
            check(LibraryIndex.match([[sound]], terms: R.terms(q), context: context, favorites: [sound.id]).first?.items.first?.id == sound.id,
                  "R LIBRARY SEARCH: metadata search must find \(q)")
        }
        let cancelled = LoadTicket()
        cancelled.cancel()
        check(LibraryIndex.match([global], terms: R.terms("night"), ticket: cancelled).isEmpty,
              "R LIBRARY SEARCH: a superseded search never computes visible results")
        let bookmark = Data([1, 2, 3])
        let scoped = LibraryIndex.midiItem(URL(fileURLWithPath: "/tmp/Kit/Patterns/Idea.mid"), subtitle: "MIDI File",
                                           keywords: ["Patterns"], scope: bookmark, kept: false)
        check(scoped.dragPayload?.kind == .midiFile && scoped.dragPayload?.scopeBookmark == bookmark
              && scoped.id.hasPrefix("linked."), "R LIBRARY SEARCH: a MIDI file in an authorized folder carries its scope and is not a deletable kept file")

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
