// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Library folders that open in place (Model/LibraryFolderMemory.swift), R LIBRARY ACCORDION
//
// Pure (Foundation only): tools/libraryaccordion/check.sh runs it on Linux too.

enum LibraryAccordionSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // The remembered list: open, closed, never toggled; the newest state wins.
        var list = LibraryFolderOpenList()
        check(list.state("a") == nil && !list.isOpen("a", default: false) && list.isOpen("a", default: true),
              "R LIBRARY ACCORDION: a folder never toggled uses the page's default")
        list.set("a", open: true)
        list.set("b", open: false)
        check(list.isOpen("a", default: false) && !list.isOpen("b", default: true), "R LIBRARY ACCORDION: a folder keeps what it was left as")
        list.set("a", open: false)
        check(list.state("a") == false && list.entries == ["0|b", "0|a"], "R LIBRARY ACCORDION: one entry per folder, the last toggled last")

        // Several folders open at once: opening one never closes another.
        var many = LibraryFolderOpenList()
        for k in ["x", "y", "z"] { many.set(k, open: true) }
        check(["x", "y", "z"].allSatisfy { many.isOpen($0, default: false) }, "R LIBRARY ACCORDION: any number of folders stay open together")

        // Saved and read back; malformed entries dropped, a repeated key keeps its newest state.
        let back = LibraryFolderOpenList(entries: list.entries + ["junk", "1|", "1|b"])
        check(back.state("a") == false && back.state("b") == true && back.entries == ["0|a", "1|b"],
              "R LIBRARY ACCORDION: the saved list reads back as it was left")

        // Bounded: the longest-untouched go first.
        var big = LibraryFolderOpenList()
        for i in 0..<(LibraryFolderOpenList.cap + 5) { big.set("k\(i)", open: true) }
        check(big.entries.count == LibraryFolderOpenList.cap && big.state("k0") == nil && big.state("k\(LibraryFolderOpenList.cap + 4)") == true,
              "R LIBRARY ACCORDION: the list keeps at most \(LibraryFolderOpenList.cap) folders, dropping the oldest")

        // A removed folder forgets itself and every folder inside it, nothing else.
        var tree = LibraryFolderOpenList()
        for k in ["s:A", "s:A/B", "s:A/B/C", "s:AB"] { tree.set(k, open: true) }
        tree.forget("s:A")
        check(tree.state("s:A") == nil && tree.state("s:A/B/C") == nil && tree.state("s:AB") == true,
              "R LIBRARY ACCORDION: removing a folder forgets only it and what is inside it")

        // Keys never collide between pages.
        let keys = [LibraryFolderKey.sampleFolder("x"), LibraryFolderKey.imported("Loops", relativePath: "x"), LibraryFolderKey.imported("Samples", relativePath: "x"),
                    LibraryFolderKey.pluginCategory("instrument", "x"), LibraryFolderKey.pluginCompany("instrument", "x"),
                    LibraryFolderKey.pluginCategory("audioEffect", "x"), LibraryFolderKey.auv3Company("instrument", "x"),
                    LibraryFolderKey.audioPatches("x"), LibraryFolderKey.presetFolder("x"), LibraryFolderKey.yourPresets("x"),
                    LibraryFolderKey.browserSection("x")]
        check(Set(keys).count == keys.count, "R LIBRARY ACCORDION: every page keeps its own folder states")

        // The tree: an open folder's contents follow it, one step in; a closed one hides them.
        struct N { let id: String; let kids: [N]? }
        let roots = [N(id: "A", kids: [N(id: "A/1", kids: [N(id: "A/1/x", kids: nil)]), N(id: "A/f", kids: nil)]),
                     N(id: "B", kids: [N(id: "B/f", kids: nil)]),
                     N(id: "C", kids: nil)]
        func shown(_ open: Set<String>) -> [String] {
            LibraryFolderTree.rows(roots, id: { $0.id }, isOpen: { open.contains($0) }, children: { $0.kids }).map { "\($0.depth):\($0.node.id)" }
        }
        check(shown([]) == ["0:A", "0:B", "0:C"], "R LIBRARY ACCORDION: closed folders show only their headers")
        check(shown(["A", "B"]) == ["0:A", "1:A/1", "1:A/f", "0:B", "1:B/f", "0:C"], "R LIBRARY ACCORDION: open folders show their contents in place, several at once")
        check(shown(["A", "A/1"]) == ["0:A", "1:A/1", "2:A/1/x", "1:A/f", "0:B", "0:C"], "R LIBRARY ACCORDION: folders inside folders open one step further in")
        check(shown(["A/1"]) == ["0:A", "0:B", "0:C"], "R LIBRARY ACCORDION: an open folder inside a closed one stays hidden (and open for later)")
        check(shown(["C"]) == ["0:A", "0:B", "0:C"], "R LIBRARY ACCORDION: an open folder not read yet shows nothing under it")
        // A tree that loops on itself (a link to a parent) stops.
        let loop = N(id: "L", kids: nil)
        let deep = LibraryFolderTree.rows([loop], id: { $0.id }, isOpen: { _ in true }, children: { [$0] }, maxDepth: 5)
        check(deep.count == 6 && deep.last?.depth == 5, "R LIBRARY ACCORDION: a folder that loops on itself stops at the depth limit")

        // A folder picked in the search opens its parents too (a Sample Folder's id may hold "/").
        check(LibraryFolderTree.ancestors(of: "ab/c=/x/y", root: "ab/c=") == ["ab/c=", "ab/c=/x"]
              && LibraryFolderTree.ancestors(of: "ab/c=", root: "ab/c=").isEmpty
              && LibraryFolderTree.ancestors(of: "zz/x", root: "ab").isEmpty,
              "R LIBRARY ACCORDION: a folder shown from the search opens every folder above it")

        // Lists are read once until the page's folders change.
        let cache = LibraryListingCache<Int>()
        var reads = 0
        cache.sync(1)
        _ = cache.value("a") { reads += 1; return 1 }
        _ = cache.value("a") { reads += 1; return 1 }
        cache.sync(1)
        _ = cache.value("a") { reads += 1; return 1 }
        check(reads == 1, "R LIBRARY ACCORDION: a redraw never lists an open folder again")
        cache.sync(2)
        _ = cache.value("a") { reads += 1; return 1 }
        check(reads == 2, "R LIBRARY ACCORDION: a change to the folders lists them again")

        // The store writes through and reads back after a relaunch.
        let suite = "DAWBREAKER.selftest.accordion"
        if let d = UserDefaults(suiteName: suite) {
            d.removePersistentDomain(forName: suite)
            let m = LibraryFolderMemory(defaults: d)
            m.set("p:1", open: true)
            m.set("p:1/2", open: true)
            m.set("p:3", open: false)
            let again = LibraryFolderMemory(defaults: d)
            check(again.isOpen("p:1") && again.isOpen("p:1/2") && !again.isOpen("p:3", default: true),
                  "R LIBRARY ACCORDION: open folders are remembered across launches")
            again.forget("p:1")
            check(!LibraryFolderMemory(defaults: d).isOpen("p:1/2"), "R LIBRARY ACCORDION: a forgotten folder stays forgotten")
            d.removePersistentDomain(forName: suite)
        }
    }
}
