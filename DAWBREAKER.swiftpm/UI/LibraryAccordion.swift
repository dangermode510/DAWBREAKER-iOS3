// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Library folders that open in place (Model/LibraryFolderMemory.swift)
//
// Two ways a Library folder opens in place, both with the folder move (UI/Motion.swift: the
// contents drop down from under the header, the chevron turns) and both remembered:
//   LibraryAccordion        a folder of a few dozen rows (plug-in categories and companies,
//                           factory patch folders, preset folders): its own state, so a tap
//                           redraws only that folder; its rows are made only while it is open.
//   tree rows               folders of files that can nest and hold thousands of sounds (Sample
//                           Folders, Loops, Samples): the page flattens the open tree into one
//                           lazy list (LibraryFolderTree.rows) and each row carries its depth,
//                           so only the rows on screen are ever made.

/// How far each level of a folder tree steps in.
enum LibraryIndent {
    static let step: CGFloat = 10
    static func of(_ depth: Int) -> CGFloat { CGFloat(min(5, max(0, depth))) * step }
}

/// The Library has one scrolling surface. Embedded sections contribute rows to it instead
/// of owning another scroll view; standalone pickers keep their original scrolling behavior.
private struct LibraryInlineKey: EnvironmentKey { static let defaultValue = false }
private struct LibraryFlatKey: EnvironmentKey { static let defaultValue = false }
private struct LibraryRevealKey: EnvironmentKey { static let defaultValue = LibraryReveal() }

struct LibraryReveal: Equatable {
    var serial = 0
    var keys: Set<String> = []
}

extension EnvironmentValues {
    var libraryInline: Bool {
        get { self[LibraryInlineKey.self] }
        set { self[LibraryInlineKey.self] = newValue }
    }
    var libraryFlat: Bool {
        get { self[LibraryFlatKey.self] }
        set { self[LibraryFlatKey.self] = newValue }
    }
    var libraryReveal: LibraryReveal {
        get { self[LibraryRevealKey.self] }
        set { self[LibraryRevealKey.self] = newValue }
    }
}

struct LibrarySectionList<Content: View>: View {
    @Environment(\.libraryInline) private var inline
    @ViewBuilder let content: () -> Content

    var body: some View {
        if inline { content() }
        else { ScrollView { content() } }
    }
}

/// A folder header with the open / closed chevron: the Library's rounded plate. `depth` steps it in under its parent.
struct LibraryFolderLabel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var icon: String = "folder"
    var appIcon: UIImage? = nil
    var iconTint: Color = Hardware.accent
    var count: Int? = nil
    let open: Bool
    var depth: Int = 0
    /// The plate's height.
    var altHeight: CGFloat = 44

    var body: some View {
        // The Library's rounded folder header (UI/LibraryLook.swift).
        LibraryFolderHeader(title: title, icon: icon, appIcon: appIcon, iconTint: iconTint, count: count, open: open, height: altHeight)
            .padding(.leading, LibraryIndent.of(depth))
    }
}

/// One Library folder that opens in place: a tap on the header drops `content` down under it,
/// another slides it back up. Its state is its own (`key`, remembered across launches), so a
/// tap redraws only this folder; `content` is made only while it is open. `forcedOpen` shows it
/// open without touching what is remembered (while a search filters the list).
struct LibraryAccordion<Header: View, Content: View>: View {
    @Environment(\.libraryReveal) private var reveal
    let key: String
    var forcedOpen = false
    var remember = true
    @ViewBuilder let header: (Bool) -> Header
    @ViewBuilder let content: () -> Content
    @State private var open: Bool
    var onToggle: ((Bool) -> Void)? = nil

    init(key: String, defaultOpen: Bool = false, forcedOpen: Bool = false, remember: Bool = true, onToggle: ((Bool) -> Void)? = nil,
         @ViewBuilder header: @escaping (Bool) -> Header, @ViewBuilder content: @escaping () -> Content) {
        self.key = key
        self.forcedOpen = forcedOpen
        self.remember = remember
        self.onToggle = onToggle
        self.header = header
        self.content = content
        if remember { _open = State(initialValue: LibraryFolderMemory.shared.isOpen(key, default: defaultOpen)) }
        else { _open = State(initialValue: defaultOpen) }
    }

    var body: some View {
        let shown = open || forcedOpen
        // Header and contents in one spacing-free stack, so a closed folder adds no gap.
        VStack(alignment: .leading, spacing: 0) {
            Button {
                let next = !shown
                Motion.run(.folder) { open = next }
                if remember { LibraryFolderMemory.shared.set(key, open: next) }
                onToggle?(next)
            } label: { header(shown) }
            .buttonStyle(.plain)
            .accessibilityHint(shown ? "Tap to close this folder." : "Tap to open this folder in place.")
            .zIndex(1)
            .id(key)
            DropDown(open: shown, alignment: .leading) { content() }
        }
        .onChange(of: reveal) { request in
            if request.keys.contains(key) { Motion.run(.folder) { open = true } }
        }
    }
}

/// A page's open folders for the tree rows: what was tapped here, over what is remembered.
/// Tapping writes through to `LibraryFolderMemory`. Toggle inside `Motion.run(.folder)`.
struct LibraryOpenFolders {
    private var tapped: [String: Bool] = [:]

    func isOpen(_ key: String, default fallback: Bool = false) -> Bool {
        tapped[key] ?? LibraryFolderMemory.shared.isOpen(key, default: fallback)
    }

    mutating func toggle(_ key: String, default fallback: Bool = false) {
        set(key, open: !isOpen(key, default: fallback))
    }

    mutating func set(_ key: String, open: Bool) {
        tapped[key] = open
        LibraryFolderMemory.shared.set(key, open: open)
    }

    /// A folder that is gone (deleted, removed from the Library): forgotten with everything in it.
    mutating func forget(_ key: String) {
        tapped = tapped.filter { $0.key != key && !$0.key.hasPrefix(key + "/") }
        LibraryFolderMemory.shared.forget(key)
    }
}

/// The note under an open folder that holds nothing to list.
struct LibraryEmptyFolderRow: View {
    var depth: Int = 0
    var text = "Empty folder"

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
            .padding(.leading, LibraryIndent.of(depth) + 46).padding(.trailing, 14)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    }
}
