// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Library folders that open in place (accordion)
//
// Every folder in the Library opens and closes where it sits: a tap on its header drops its
// contents down underneath (the chevron turns), another tap slides them back up. Folders inside
// folders do the same, indented one step per level. Any number can be open at once (browsing
// samples means hopping between folders); nothing else closes when one opens. Each folder's
// state is remembered across launches by a key (`LibraryFolderKey`), so the Library opens the
// way it was left.
//
// The pure parts (the remembered list, the tree flattening) have no SwiftUI or UIKit and are
// checked on Linux by tools/libraryaccordion/check.sh and on the iPad by R LIBRARY ACCORDION
// (Tests/LibraryAccordionSelfTest.swift). The views are UI/LibraryAccordion.swift.

/// The remembered open / closed folders: one entry per folder that was ever toggled, "1|key"
/// open or "0|key" closed, the most recently toggled last. Folders never toggled use the page's
/// default. Holds at most `cap` entries; the longest-untouched go first.
struct LibraryFolderOpenList: Equatable {
    static let cap = 2_000
    /// Keys, the most recently toggled last.
    private var order: [String] = []
    /// Key → open, for a quick look-up while a list draws.
    private var states: [String: Bool] = [:]

    /// The saved form: "1|key" open, "0|key" closed, oldest first.
    var entries: [String] { order.map { (states[$0] == true ? "1|" : "0|") + $0 } }

    init(entries: [String] = []) {
        // Old or hand-edited lists: anything malformed is dropped, a repeated key keeps its newest.
        for e in entries {
            guard e.count > 2, e.hasPrefix("1|") || e.hasPrefix("0|") else { continue }
            set(String(e.dropFirst(2)), open: e.hasPrefix("1|"))
        }
    }

    /// Open (true), closed (false) or never toggled (nil).
    func state(_ key: String) -> Bool? { states[key] }

    func isOpen(_ key: String, default fallback: Bool) -> Bool { states[key] ?? fallback }

    mutating func set(_ key: String, open: Bool) {
        guard !key.isEmpty else { return }
        if states.updateValue(open, forKey: key) != nil, let i = order.firstIndex(of: key) { order.remove(at: i) }
        order.append(key)
        if order.count > LibraryFolderOpenList.cap {
            let gone = order.prefix(order.count - LibraryFolderOpenList.cap)
            for k in gone { states[k] = nil }
            order.removeFirst(gone.count)
        }
    }

    /// Forgets a folder and every folder inside it (`key` + "/…"): a deleted or removed folder.
    mutating func forget(_ key: String) {
        let inside = key + "/"
        order.removeAll { k in
            guard k == key || k.hasPrefix(inside) else { return false }
            states[k] = nil
            return true
        }
    }
}

/// One key per Library folder, namespaced by page so two pages never share a state.
enum LibraryFolderKey {
    static func sampleFolder(_ folderID: String) -> String { "samplefolders:" + folderID }
    /// A folder under Library › Loops / Samples, by its path under the page's own folder.
    static func imported(_ page: String, relativePath: String) -> String { "imported." + page.lowercased() + ":" + relativePath }
    static func pluginCategory(_ kind: String, _ folder: String) -> String { "plugins." + kind + ".category:" + folder }
    static func pluginCompany(_ kind: String, _ company: String) -> String { "plugins." + kind + ".company:" + company }
    static func auv3Company(_ kind: String, _ company: String) -> String { "auv3." + kind + ":" + company }
    static func audioPatches(_ folder: String) -> String { "audiopatches:" + folder }
    static func presetFolder(_ id: String) -> String { "presets:" + id }
    static func yourPresets(_ plugin: String) -> String { "presets:yours/" + plugin }
    static func browserSection(_ name: String) -> String { "browser:" + name }
    /// A genre folder of Library › MIDI Files › Factory Patterns.
    static func midiPatterns(_ genre: String) -> String { "midipatterns:" + genre }
}

/// A row of a folder tree as it shows: the node and how deep it sits (0 = top).
struct LibraryTreeRow<Node> {
    let node: Node
    let depth: Int
}

enum LibraryFolderTree {
    /// The rows that show, top to bottom: every root, and under each open folder its children
    /// (folders first as given), recursively. `children` returns nil while a folder's list is
    /// not read yet (it shows open, empty). `limit` stops runaway trees (links that loop).
    static func rows<Node>(_ roots: [Node], id: (Node) -> String, isOpen: (String) -> Bool,
                           children: (Node) -> [Node]?, maxDepth: Int = 32) -> [LibraryTreeRow<Node>] {
        var out: [LibraryTreeRow<Node>] = []
        func walk(_ nodes: [Node], _ depth: Int) {
            for n in nodes {
                out.append(LibraryTreeRow(node: n, depth: depth))
                if depth < maxDepth, isOpen(id(n)), let kids = children(n) { walk(kids, depth + 1) }
            }
        }
        walk(roots, 0)
        return out
    }

    /// The keys of `key`'s parents, outermost first ("a/b/c" → "a", "a/b"), for a folder that
    /// should show open (picked in the search results). `root` is the part that is one name even
    /// if it holds "/" (a Sample Folder's bookmark id).
    static func ancestors(of path: String, root: String) -> [String] {
        guard path.hasPrefix(root), path.count > root.count else { return [] }
        let rest = path.dropFirst(root.count).split(separator: "/").map(String.init)
        var out = [root]
        var walked = root
        for part in rest.dropLast() {
            walked += "/" + part
            out.append(walked)
        }
        return out
    }
}

/// The remembered list, kept in UserDefaults. Main thread only. Each folder view reads its
/// own state once when it is made and writes it on a tap, so a toggle redraws only that folder.
final class LibraryFolderMemory {
    static let shared = LibraryFolderMemory()
    static let storeKey = "DAWBREAKER.LibraryOpenFolders"

    private var list: LibraryFolderOpenList
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        list = LibraryFolderOpenList(entries: defaults.stringArray(forKey: LibraryFolderMemory.storeKey) ?? [])
    }

    func isOpen(_ key: String, default fallback: Bool = false) -> Bool { list.isOpen(key, default: fallback) }

    func set(_ key: String, open: Bool) {
        guard list.state(key) != open else { return }
        list.set(key, open: open)
        defaults.set(list.entries, forKey: LibraryFolderMemory.storeKey)
    }

    func forget(_ key: String) {
        list.forget(key)
        defaults.set(list.entries, forKey: LibraryFolderMemory.storeKey)
    }
}

/// A folder's list read once and kept while the page is up (a page redraws often: every tick
/// of the preview player), so an open tree never lists the disk again on a redraw. `clear()`
/// when the folders change (an import, a delete, the app back in front), or `sync` a generation
/// number. Main thread.
final class LibraryListingCache<Value> {
    private var store: [String: Value] = [:]
    private var generation = 0

    /// Call at the top of the page's body with a number the page bumps whenever its folders
    /// change: a new number drops every kept list, so the redraw reads the disk again.
    func sync(_ generation: Int) {
        guard generation != self.generation else { return }
        self.generation = generation
        store.removeAll()
    }

    func value(_ key: String, load: () -> Value) -> Value {
        if let v = store[key] { return v }
        let v = load()
        store[key] = v
        return v
    }

    func clear() { store.removeAll() }
}


/// A direct directory read, called only from a utility worker by the Sample Folder
/// browser (the caller owns any security scope). Kept Foundation-only for fixture
/// tests against real directories, including missing and empty folders.
struct LibraryFolderEntries {
    var folders: [URL] = []
    var files: [URL] = []

    static func read(_ url: URL, audioExtensions: Set<String>) throws -> LibraryFolderEntries {
        let items = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        let sorted = items.sorted {
            $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
        }
        var result = LibraryFolderEntries()
        for url in sorted {
            let directory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if directory {
                result.folders.append(url)
            } else if audioExtensions.contains(url.pathExtension.lowercased()) {
                result.files.append(url)
            }
        }
        return result
    }
}

/// Main-thread scheduler for file-provider listings. Work itself runs on one utility
/// queue. A newer requested tree replaces pending work; one uninterruptible Files
/// provider call may finish, but can never publish into a changed/closed tree.
struct LibraryListingPlan<Request, Value> {
    struct Read {
        let serial: UInt64
        let generation: Int
        let key: String
        let request: Request
    }

    private var generation: Int?
    private var serial: UInt64 = 0
    private var wanted: [(key: String, request: Request)] = []
    private var values: [String: Value] = [:]
    private(set) var inFlight: Read?

    func value(_ key: String, generation: Int) -> Value? {
        self.generation == generation ? values[key] : nil
    }

    /// Called from view lifecycle events, not from body. Only the newest missing
    /// open folders are wanted; duplicate IDs never start duplicate reads.
    mutating func submit(_ missing: [(key: String, request: Request)], generation: Int) -> Read? {
        if self.generation != generation {
            self.generation = generation
            values.removeAll()
        }
        var seen = Set<String>()
        wanted = missing.filter { values[$0.key] == nil && seen.insert($0.key).inserted }
        return next()
    }

    mutating func invalidate(_ key: String) { values[key] = nil }

    /// Finish the matching read. Return true if its result now belongs to the
    /// current tree; a closed folder or older refresh must not republish.
    mutating func finish(_ read: Read, value: Value) -> Bool {
        guard inFlight?.serial == read.serial else { return false }
        inFlight = nil
        guard generation == read.generation, wanted.contains(where: { $0.key == read.key }) else { return false }
        values[read.key] = value
        return true
    }

    mutating func next() -> Read? {
        guard inFlight == nil, let generation,
              let entry = wanted.first(where: { values[$0.key] == nil }) else { return nil }
        serial &+= 1
        let read = Read(serial: serial, generation: generation, key: entry.key, request: entry.request)
        inFlight = read
        return read
    }
}
